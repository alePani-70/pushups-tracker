# Konatus para Wear OS: spec de producto y técnica

> Estado: **borrador para revisión de Ale** · fecha: 2026-12-09 · baseline del teléfono: Konatus 1.1.3 (`1492a80`, `pubspec.yaml` `version: 1.1.3+5`, Drift `schemaVersion => 4`).
> Documento hermano: [`implementation-plan.md`](implementation-plan.md).
> Convención: **[Supuesto]** marca algo que no se pudo verificar en el código; **[Decisión abierta]** marca algo que tiene que resolver Ale (están juntas en el §13).

---

## 0. Resumen

Una app **Wear OS nativa (Kotlin + Compose for Wear OS)**, *standalone-first*, con el mismo `applicationId` (`com.apanizza.pushups_tracker`) y la misma firma que la app del teléfono. El reloj:

- trae los **mismos planes JSON bundleados** que el teléfono (`pushups_tracker/assets/plans/`);
- recibe del teléfono un **snapshot** chico (plan activo, posición, próxima sesión, unidades) por el Wearable Data Layer;
- corre los workouts de **fuerza** (sets + descanso) y de **intervalos 5K** (segmentos por tiempo/distancia) con una **máquina de estados espejo** de `WorkoutBloc`, **sin teléfono** si hace falta;
- guarda cada sesión terminada en un **outbox** local y la sincroniza; el **teléfono sigue siendo la fuente de verdad** de la progresión, el calendario y los tests;
- cuando la progresión llega a un **gate** (test de agotamiento, test final, plan completado) muestra *continuá en el teléfono*.

---

## 1. Lo que hay hoy en el teléfono (base verificada)

| Área | Archivo | Lo que importa para el reloj |
|---|---|---|
| Formato de planes | `pushups_tracker/lib/data/plan.dart`, `assets/plans/{manifest.json,pushups_100.json,pullups_50.json,couch_to_5k.json}` | Schema v2 (`"version": 2`). Top-level: `id`, `name`, `description`, `source?`, `kind` (`strength_sets` \| `run_intervals`), `unit`, `exercise{singular,plural}`, `notes?`, `initialTest?`, `weeks[]`, `exhaustionTests?`, `finalTest?`. Semana: `week`, `columnLabels?`, `days[]`. Día: `restSeconds?` (default 60 fuerza / 0 run), `notes?`, `steps[]`. Paso fuerza: `{type:"set", reps:[…por columna], isPlus}`. Paso run: `{type:"segment", durationSec \| distanceM, pace: walk\|jog\|run, notes?}`. |
| Tamaño de los planes | idem | `pushups_100.json` ≈ 26 KB, `pullups_50.json` ≈ 26 KB, `couch_to_5k.json` ≈ 52 KB. Máx. 9 pasos/día en fuerza, 18 segmentos/día en el 5K. La semana 12 del 5K usa `distanceM` (4000/4500/5000). |
| Resolución de un día | `Plan.planFor(week, day, column)` → `PlanDay` (`lib/domain/models/plan_day.dart`) | La columna se *clampa* a `1..columnCount(week)`; plan sin columnas → `column = null`. `PlanStep` sellado: `RepStep(reps,isPlus)` / `RunSegmentStep(durationSec\|distanceM, pace)`. |
| Estado de sesión | `lib/domain/models/workout_state.dart` | `WorkoutState` (week, day 0-based, column, currentSetIndex, restEndsAt, segmentStartedAt/EndsAt/PausedAt, status, sets, workoutId, startedAt) y `SetState` (index, prescribed, isPlus, performed, restExtendedSec, unit `reps\|seconds\|meters`, pace, dbId, elapsedSec). Todo serializable a JSON. |
| Máquina de estados | `lib/presentation/workout_session/bloc/workout_bloc.dart` + `workout_event.dart` + `workout_state_bloc.dart` | Eventos: `WorkoutStarted`, `WorkoutRestored`, `RepAdded/RepRemoved`, `SetCompleted`, `StepCompleted(performed?)`, `StepSelected(index)`, `SegmentStarted/Ticked/Paused/Resumed`, `RestTicked/RestExtended(seconds)/RestSkipped`, `WorkoutSaved(repeat)`, `WorkoutDiscarded`. Timers por *wall clock*. Snapshot de crash recovery en `SessionStore` (`SharedPreferences`, key `active_session_v1`). |
| Progresión | `lib/services/progression_service.dart`, `lib/domain/routing/routing_engine.dart` | `onWorkoutCompleted` → `routeWorkoutCompletion`: `next_day` \| `next_week` \| `exhaustion_test` \| `final_test` \| `completed`. `onWorkoutIncomplete(slotId)`, `repeatWorkout(week, day)`, `repeatLastWorkout()`. Única escritora de `plan_states.currentWeek/currentDay/currentColumn/pendingTest`. |
| Calendario | `lib/services/reschedule_engine.dart` | `rebuildSchedule()` regenera los slots pendientes desde la posición: backlog de incompletos (slots con `resumeWorkoutId`) → test pendiente → días → gates (`getExhaustionTestAfterWeek`) → test final. Skip = `handleMissedSlot(slotId, status:'skipped')` + rebuild desde mañana. **Todas las mutaciones de posición terminan en `rebuildSchedule`.** |
| DB | `lib/data/database.dart` (Drift, `schemaVersion => 4`) | Tablas `users`, `plan_states` (PK `planId`, `status` not_started\|active\|paused\|completed, `currentWeek/Day/Column`, `pendingTest` ET1..ET3\|final), `scheduled_slots` (`kind` workout\|exhaustion\|final_test, `status` pending\|done\|missed\|rescheduled\|skipped, `resumeWorkoutId`), `workouts` (`status` completed\|incomplete\|abandoned, `startedAt/finishedAt`, `repeatFlag`), `workout_steps` (`stepIndex`, `unit`, `prescribed`, `isPlus`, `pace`, `performed` null = no intentado, `restExtendedSec`, `elapsedSec`), `tests`. **No hay ningún identificador externo/idempotente** en `workouts`. |
| Persistencia de un workout | `WorkoutBloc._onSaved` | Transacción: slot ad-hoc si no hay `slotId`; insert/update de `workouts` + `workout_steps`; luego `updateSlotStatus(done)` + `onWorkoutCompleted` o `onWorkoutIncomplete`/`repeatWorkout`. Esta lógica vive **dentro del Bloc** (hay que extraerla para reutilizarla con resultados del reloj, §6.6). |
| Home / Next Up | `lib/presentation/dashboard/dashboard_screen.dart` | Next Up = primer slot `pending` (`getPendingSlots(limit: 6)`, ordenado por `dueAt`). Puede ser un resume (`resumeWorkoutId`) o un test. Recarga en `AppLifecycleState.resumed`. ⋮ → *Repeat last workout* / *Start this workout over*. SKIP con UNDO. |
| Unidades | `lib/domain/models/units.dart`, `lib/services/app_settings.dart` (`settings.units`) | Storage siempre en metros; `formatDistance(meters, units)` → `0.40 km` / `3.11 mi`. |
| Tema | `design/round1/aurora/tokens.json`, `lib/presentation/theme/app_theme.dart` | Dark: surface `#0A0E14`, primary `#5CD6F5`, secondary `#A996FF`, tertiary `#7DF2CF`, success `#4FE0A0`, warning `#FFB86B`, error `#FF6B81`, gradiente `#8B6CFF → #3CC8F5 → #6AF0C8` (stops 0 / .55 / 1). Pace: walk = success, jog = primary, run = error (`run_session_view.dart`, `PaceStyle`). |
| Android | `pushups_tracker/android/app/build.gradle.kts`, `AndroidManifest.xml`, `MainActivity.kt` | `applicationId = "com.apanizza.pushups_tracker"`, `minSdk = 26`. Firma de release: `android/key.properties` si existe; **hoy no existe**, así que el release cae a la debug key. El cert del debug keystore de la Mac (`~/.android/debug.keystore`, `CN=Android Debug`) tiene SHA-256 `98:77:DB:FC:A7:34:B2:4F:…:07:1B:1B:7B` (el "9877…"). `MainActivity` es un `FlutterActivity` vacío: no hay platform channels propios todavía. |

Dos hallazgos que condicionan la spec:

1. **`StepSelected` existe en el Bloc pero ninguna pantalla del teléfono lo dispara** (sólo tests). BACK/SKIP de pasos van a ser una capacidad *nueva en la UI*, aunque el reducer ya la soporta. El reloj tiene que copiar la semántica del reducer, no una UI que no existe.
2. **En el teléfono, el descanso sólo se puede saltar después de que termina el descanso base** (`canSkip = restSecondsRemaining <= restExtendedSec` en `workout_session_screen.dart`; el botón dice `REST…` hasta entonces). El reducer (`RestSkipped`) no tiene esa restricción. Ver §5.4 y [Decisión abierta D6].

---

## 2. Objetivo y alcance

### 2.1 Objetivo

Seguir el plan activo **desde la muñeca**: ver qué toca hoy, hacer el workout de fuerza (flexiones/dominadas) o los intervalos del 5K con descanso, avanzar y retroceder pasos, pausar, terminar, y sincronizar con el teléfono. **Durante el workout el teléfono puede no estar** (quedó en la mochila, sin batería o fuera de alcance de BT).

### 2.2 En alcance v1

- Home/Next Up con el plan activo y la próxima sesión según el último snapshot.
- Workout de fuerza: sets con objetivo (`isPlus` incluido), registro de reps, descanso con timer, `+15 s`, saltear descanso, BACK/SKIP de pasos, terminar completo/incompleto, descartar.
- Workout de intervalos: segmentos por tiempo (auto-avance por reloj de pared) y por distancia (`Done` manual), pausa/reanudar, terminar segmento antes, BACK/SKIP.
- Retomar una sesión incompleta que viene del teléfono (slot con `resumeWorkoutId`).
- Recuperación ante crash/kill del proceso (equivalente a `SessionStore`).
- Ongoing Activity + ambient mode + hápticas.
- Outbox local, sync por Data Layer, acks, idempotencia, resolución de conflictos.
- Estado de sync visible y pantallas de gate (*continuá en el teléfono*).

### 2.3 Fuera de alcance v1

| Fuera | Por qué / qué pasa en su lugar |
|---|---|
| Registro, onboarding, perfil, schedule | Se configuran en el teléfono. El **test inicial vive en el onboarding/plan picker del teléfono** (`OnboardingScreen` → `PlanStartScreen`), nunca en el reloj. |
| Cambio de plan, pausa/reanudar plan | `PlanActivationService` sólo en el teléfono. El reloj refleja el plan activo del snapshot. |
| Historial, gráficos, analytics, progreso | Pantallas del teléfono (`progress_screen.dart`, etc.). **Ojo: "sin registro/historial" no significa que el reloj no guarde nada.** El reloj **sí persiste el resultado de cada sesión y sus pasos** (lo mismo que termina en `workouts` + `workout_steps`) hasta que el teléfono confirma que lo aplicó. Lo que no hay es *UI* de historial. |
| Tests de agotamiento (ET1–ET3) y test final | Si la posición tiene `pendingTest != null`, o la rutina local predice `exhaustion_test` / `final_test` / `completed`, el reloj muestra *continuá en el teléfono* y no ofrece workouts. Candidato v2 (son "max reps", técnicamente simples). |
| Skip/postergar slot y Repeat | Son mutaciones del **calendario** (`handleMissedSlot`, `repeatLastWorkout`) que sólo tienen sentido con los slots del teléfono. v1: sólo en el teléfono. Candidato v1.1 como *comando online* (§6.9). |
| Notificaciones/recordatorios de slots | Los recordatorios los agenda el teléfono (`NotificationService`); Wear OS ya puentea las notificaciones del teléfono. El reloj no agenda recordatorios propios. |
| Voz del coach | El pack pre-renderizado (`assets/voice/`, español, `just_audio`) queda sólo en el teléfono. El reloj usa hápticas. |
| GPS, ritmo, frecuencia cardíaca | Decisión vigente del producto: el 5K es prescriptivo, sin GPS ni medición de ritmo. HR queda como idea v2 (Health Services). |
| Social, compartir, export | No. |
| Auto-conteo de reps con sensores | **Spike/experimental, v2** (§7.3). v1 es entrada manual. |
| Actualizaciones in-app desde GitHub en el reloj | v1 se instala por `adb` (§10). [Decisión abierta D11]. |
| Tiles y complications | v2 (una Tile "Next Up" es lo primero a sumar). |
| iOS / watchOS | Wear OS no se empareja con iPhone; fuera. |

---

## 3. User stories y acceptance criteria

IDs `US-n`; los criterios `AC-n.m` son verificables en emulador o reloj real. El plan de implementación los referencia.

| ID | Historia | Acceptance criteria |
|---|---|---|
| **US-1** | Como Ale, quiero ver en el reloj qué workout me toca, sin abrir el teléfono. | **AC-1.1** Con snapshot válido, Home muestra nombre del plan, `Week W · Day D+1`, columna (si el plan tiene columnas) y el resumen del día (`10 · 12 · 7 · 7 · 9+` o `Walk/jog intervals · 18 segments · ~34 min`), igual que `PlanDay.shortDescription` / `metaLine`. **AC-1.2** Si el Next Up del teléfono es un resume, Home dice `Resume · 2 of 5 sets done`. **AC-1.3** Home muestra la edad del snapshot (`Synced 3 min ago`) y la cantidad de resultados pendientes en el outbox. **AC-1.4** Sin snapshot nunca recibido, Home muestra la pantalla de vinculación (§8.8) y ningún botón START. |
| **US-2** | Como Ale, quiero hacer un workout de fuerza contando las reps en el reloj. | **AC-2.1** START crea la sesión con los mismos pasos que `Plan.planFor(week, day, column)` (prescribed e `isPlus` idénticos, verificado por test de paridad). **AC-2.2** Puedo registrar las reps del set con tap (+1, háptica corta) o confirmando el objetivo precargado y ajustando con la corona; `−1`/undo nunca baja de 0. **AC-2.3** `Done` en un set no-último inicia el descanso de `restSeconds` del día; en el último set termina la sesión (`complete`). **AC-2.4** Terminar un set con 0 reps pide confirmación (`End this set with 0 reps?`), igual que el teléfono. |
| **US-3** | Como Ale, quiero un timer de descanso que me avise aunque la pantalla esté apagada. | **AC-3.1** El descanso se calcula contra `restEndsAt` (reloj de pared): con la app en background o el proceso muerto, al volver muestra el tiempo correcto o ya avanzó al set siguiente. **AC-3.2** Al terminar el descanso el reloj vibra (patrón "rest over") con pantalla apagada y en ambient, con un desvío ≤ 2 s. **AC-3.3** `+15 s` suma 15 s a `restEndsAt` y a `restExtendedSec` del set. **AC-3.4** Saltear descanso respeta la regla elegida en D6. |
| **US-4** | Como Ale, quiero ir al paso anterior o saltear el actual. | **AC-4.1** BACK y SKIP siguen exactamente §5.2/§5.3 (tests de reducer). **AC-4.2** Un paso salteado queda con `performed = null` y aparece como *skipped* en el resumen. **AC-4.3** BACK nunca borra lo registrado en pasos posteriores. |
| **US-5** | Como Ale, quiero hacer los intervalos del 5K desde el reloj. | **AC-5.1** El primer segmento arranca con START; los siguientes encadenan solos (timed) igual que `_catchUp`. **AC-5.2** Cada cambio de segmento vibra con un patrón distinto según el pace entrante (walk/jog/run) y los últimos 3 s de un segmento por tiempo dan un tick háptico. **AC-5.3** Pausa congela el segmento; reanudar corre `segmentStartedAt/EndsAt` por el tiempo pausado. **AC-5.4** Un segmento por distancia sólo termina con `Done`; registra `performed = distanceM` y `elapsedSec` real. **AC-5.5** Con la pantalla apagada 10 min durante una sesión por tiempo, al volver los segmentos vencidos están completos con `elapsedSec = prescribed`. |
| **US-6** | Como Ale, quiero terminar una sesión antes y que quede guardada como incompleta. | **AC-6.1** `End workout` ofrece `Save as incomplete` / `Discard` / `Keep going`. **AC-6.2** Guardar incompleta encola un resultado `status: incomplete`; al aplicarse en el teléfono aparece un slot de resume desde el primer paso con `performed == null` (mismo comportamiento que `_resume`). **AC-6.3** `Discard` pide confirmación y no encola nada. |
| **US-7** | Como Ale, quiero entrenar con el teléfono lejos y que todo se sincronice después. | **AC-7.1** Con BT apagado en el teléfono, puedo hacer ≥ 3 sesiones seguidas (si no hay gate en el medio); cada una avanza la posición *local provisional* del reloj. **AC-7.2** Al reconectar, el outbox se vacía en orden de `startedAt`, y el teléfono termina en la misma posición que si las sesiones se hubieran hecho en el teléfono. **AC-7.3** Reenviar el mismo resultado N veces produce exactamente 1 fila en `workouts` (idempotencia por `sessionId`). |
| **US-8** | Como Ale, quiero saber si algo no se sincronizó o si tengo que ir al teléfono. | **AC-8.1** Cada resultado muestra su estado: `Saved on watch` → `Delivered to phone` → `Applied`. **AC-8.2** Si el teléfono recibió pero la app no está abierta, el reloj dice `Open Konatus on your phone to apply`. **AC-8.3** Un gate muestra `Exhaustion test due — continue on your phone` (o final/completed) y no ofrece START. **AC-8.4** Un conflicto (§6.7) se ve en el teléfono como banner en Home y en el reloj como `Recorded, plan not advanced`. |
| **US-9** | Como Ale, quiero que un crash o reinicio del reloj no me haga perder la sesión. | **AC-9.1** Matar el proceso (`adb shell am kill`) en medio de un set, un descanso o un segmento y reabrir restaura la sesión con el mismo estado que `WorkoutRestored` (incluido el catch-up por reloj de pared). **AC-9.2** Un resultado ya encolado sobrevive a reinicio del reloj. |
| **US-10** | Como Ale, quiero ver la sesión en curso desde la esfera y que la pantalla no me la cierre. | **AC-10.1** Durante una sesión hay una Ongoing Activity (ícono en la esfera + entrada en recientes) que vuelve a la pantalla actual. **AC-10.2** En ambient se ve paso, objetivo y la hora de fin del descanso/segmento, sin colores rellenos. **AC-10.3** Swipe-to-dismiss está deshabilitado durante la sesión; salir es una acción explícita. |

---

## 4. Stack

### 4.1 Decisión: nativo Kotlin + Jetpack Compose for Wear OS

| Criterio | Kotlin + Compose for Wear OS | Flutter en Wear OS |
|---|---|---|
| Standalone (correr sin teléfono) | Nativo, `com.google.android.wearable.standalone = true`. | Posible, pero sin soporte oficial de Flutter para Wear; el embedding y los plugins están pensados para el teléfono. |
| UI redonda, rotary/corona, curved text, `ScalingLazyColumn`, `TimeText`, swipe-to-dismiss | Componentes oficiales (`androidx.wear.compose`). | A mano o vía paquetes comunitarios; rotary input y curved layouts limitados. |
| Ongoing Activity, ambient | `androidx.wear:wear-ongoing`, `AmbientLifecycleObserver` (`androidx.wear:wear`). | Necesita código nativo igual (plugins chicos o platform channels). |
| Wearable Data Layer | `play-services-wearable` directo (`DataClient`, `MessageClient`, `CapabilityClient`, `WearableListenerService`). | Plugins comunitarios con mantenimiento irregular; el listener en background igual es Kotlin. |
| Background (timers con pantalla apagada, foreground service, alarmas) | APIs Android directas. | El engine Dart no corre de manera confiable en background sin trabajo nativo; un `FlutterEngine` headless en un reloj es caro. |
| Sensores (auto-conteo v2) | `SensorManager` a 50–100 Hz, batching, `HIGH_SAMPLING_RATE_SENSORS`. | Plugins existen, pero el procesamiento por muestra cruzando el channel es ineficiente. |
| Arranque, memoria, APK | Liviano. | Engine Flutter (+ ~10 MB, arranque en frío lento en hardware de reloj). |
| Reutilizar código Dart | ✗ (hay que portar reducer y parser). | ✓ (único punto a favor real). |

**Conclusión:** Flutter/Wear sólo ahorraría portar ~1 000 líneas de dominio (`workout_bloc.dart`, `workout_state.dart`, `plan.dart`, `plan_day.dart`, parte de `routing_engine.dart`), pero todo lo diferencial del reloj (standalone, ongoing activity, ambient, Data Layer, background, sensores) termina siendo nativo igual. El riesgo de divergencia del port se controla con **fixtures de paridad** compartidos (§11 del plan).

### 4.2 Versiones y librerías

| Tema | Elección | Nota |
|---|---|---|
| `minSdk` | **30** (Wear OS 3) | Galaxy Watch4+ y Pixel Watch corren Wear OS 3+. Reloj de Ale: **Galaxy Watch 6/7, Wear OS 6.0** (redondo; bisel físico sólo en el 6 Classic, el resto usa bisel táctil/botones). Si el reloj corre Wear OS 5 / One UI 6 Watch, todo el diseño aplica igual; sólo cambia la imagen de emulador y el `targetSdk`. |
| `targetSdk` / `compileSdk` | El más alto instalado y soportado por AGP al momento (hoy hay `android-34/35/36` en `~/Library/Android/sdk/platforms`) | Con target ≥ 34 aplican los tipos obligatorios de foreground service (§8.9). |
| UI | Jetpack Compose for Wear OS (`androidx.wear.compose:*`), Material 3 for Wear si está estable en la versión fijada en F1; si no, Material (M2.5) | No usar `androidx.compose.material` del teléfono en el reloj. |
| Navegación | `SwipeDismissableNavHost` (wear navigation) | Swipe-to-dismiss deshabilitado dentro de la sesión. |
| Persistencia | **Room** (outbox, sesión activa, snapshot, posición local) | Room y no DataStore porque "terminar sesión" tiene que ser **una transacción**: insertar en outbox + mover posición local + borrar sesión activa. DataStore sólo para preferencias del reloj (modo de conteo, hápticas). |
| JSON | `kotlinx.serialization` | Parseo de planes (mismos archivos) y payloads del protocolo. `ignoreUnknownKeys = true` para tolerar campos nuevos del teléfono. |
| Concurrencia | Coroutines + `StateFlow` | El reducer es una función pura `(state, event, now) → (state, effects)`. |
| Data Layer | `com.google.android.gms:play-services-wearable` | Mismo paquete y firma en ambos lados (§6.1). |
| Ongoing / ambient | `androidx.wear:wear-ongoing`, `androidx.wear:wear` (`AmbientLifecycleObserver`) | |
| Hápticas | `Vibrator` / `VibrationEffect` (composiciones si el hardware las soporta) | |
| Tests | JUnit5/JUnit4 + Turbine para flows, Robolectric para Room, Compose UI tests en emulador Wear | |

---

## 5. Dominio del workout (espejo del teléfono)

### 5.1 Modelo

El reloj replica **1:1** `WorkoutState` / `SetState` (mismos nombres de campos, mismos valores de `unit` y `pace`), de modo que el JSON de una sesión del reloj sea estructuralmente el mismo que el snapshot de `SessionStore` (`'workout': WorkoutState.toJson()`). Diferencias permitidas:

- `dbId` y `workoutId` no existen en el reloj; en su lugar `resumeWorkoutId` (id del teléfono, sólo para reanudar) y `sessionId` (UUID v4 generado al START).
- Se agrega `skipped: Boolean` derivado = `performed == null` al cerrar la sesión (sólo para la UI del resumen; **no** se envía, el teléfono ya interpreta `performed == null` como "no intentado").

Construcción de los pasos: igual que `WorkoutBloc._stepState` — `RepStep → SetState(index, prescribed = reps, isPlus)`, `RunSegmentStep → SetState(index, prescribed = durationSec ?: distanceM, unit = seconds|meters, pace)`. Descanso: `restSeconds` del día (`Plan.planFor`), default 60 en fuerza, 0 en run.

### 5.2 BACK (paso anterior)

Mapea a `StepSelected(index)`; el reducer del teléfono **sólo mueve `currentSetIndex`, cancela descanso y segmento, y no borra ningún `performed`**. Semántica exacta en el reloj:

| Contexto | BACK hace | Datos |
|---|---|---|
| Set `n` activo (fuerza), `n > 0` | `StepSelected(n − 1)`. | El set `n−1` muestra su `performed` actual como contador; los taps **suman** sobre ese valor (`(performed ?? 0) + 1`) y `Done` lo vuelve a registrar (`performed ?? 0`). El set `n` conserva lo que tuviera. |
| Descanso después del set `n` | `StepSelected(n)`: vuelve **al set recién hecho** para corregirlo (durante el descanso `currentSetIndex` sigue en `n`; `_advanceToNextSet` recién incrementa al terminar). | Se cancela el descanso y su alarma; el `restExtendedSec` ya sumado al set `n` queda. Al volver a `Done` arranca un descanso nuevo completo. |
| Segmento `n` (run) sin arrancar o corriendo | `StepSelected(n − 1)`; el segmento elegido queda **esperando `SegmentStarted`** (no arranca solo). | Si el segmento `n` estaba corriendo, **su tiempo no se registra** (`clearSegment`). El `performed`/`elapsedSec` del `n−1` queda hasta que se vuelva a completar, que los sobreescribe (`elapsedSec` explícitamente recalculado, ver comentario en `_completeSegment`). |
| Paso 0 | Deshabilitado. | — |
| Sesión `complete` (resumen) | **No disponible en v1.** | `_onStepSelected` ignora el evento salvo en `active`/`resting`, así que hoy no se puede volver desde `complete`. Soportarlo exige cambiar el reducer en **ambos** lados; queda como posible v1.1 ("Edit last set"). |

### 5.3 SKIP

| Contexto | SKIP hace | Datos |
|---|---|---|
| Set `n` activo, `n < último` | `StepSelected(n + 1)`. | `performed` del set `n` **no se toca**: si nunca se registró queda `null` (= no intentado). Si había taps sin `Done`, esos taps **quedan** en `performed` (el reducer suma taps directo sobre `performed`). [Decisión abierta D7: el reloj debería limpiar los taps de un set salteado? Recomendación: pedir confirmación `Skip set with 4 reps counted?` y, si confirma, conservarlos — que es lo que haría el reducer]. Sin descanso. |
| Descanso | `RestSkipped` (sujeto a D6). | Avanza al set siguiente. |
| Segmento `n` (run), `n < último` | `StepSelected(n + 1)`; el siguiente **espera START** (no encadena). | Segmento `n` sin registrar (`performed` queda como estaba, típicamente `null`). Distinto de *End segment now* (= `END EARLY`/`DONE` del teléfono = `StepCompleted(performed: elapsed)`), que **sí** registra y **sí** encadena. |
| Último paso | No hay `n+1`: SKIP abre el diálogo *End workout* (§5.6). | El último paso queda `null`. |
| **Skip workout/slot** | **No en v1** (§2.3). | — |

### 5.4 Descanso

- `Done` en un set no-último → `status = resting`, `restEndsAt = now + restSeconds`, alarma háptica a `restEndsAt`.
- `+15 s` → `RestExtended(15)` (mismo valor que el teléfono).
- Auto-avance al llegar a 0 (`RestTicked` → `_advanceToNextSet`).
- **Saltear descanso:** el teléfono lo habilita recién cuando `restSecondsRemaining <= restExtendedSec` (terminó el descanso base). [Decisión abierta D6]. Recomendación: **misma regla que el teléfono** (fidelidad al programa y paridad), con el botón mostrando el tiempo restante del descanso base mientras está deshabilitado.

### 5.5 Pausa

- **Run:** `SegmentPaused` / `SegmentResumed`, idéntico al teléfono (catch-up antes de pausar; al reanudar se desplazan `segmentStartedAt/EndsAt`).
- **Fuerza:** el teléfono **no tiene pausa** en fuerza (el set no tiene reloj; el descanso es reloj de pared). El reloj tampoco la agrega: salir de la app no pierde nada y el descanso se puede extender con `+15 s`. "Pausar la sesión" = dejarla en curso y volver desde Home (`Resume session`) o desde la Ongoing Activity. [Supuesto razonable; si Ale quiere pausar el descanso, es un evento nuevo en ambos reducers.]

### 5.6 Fin de sesión

| Situación | Acción | Resultado encolado |
|---|---|---|
| Se completó el último paso (`status = complete`; ojo: el reducer marca `complete` al terminar el último paso **aunque haya pasos salteados**) | Resumen → `Save` (primario). Si hay pasos salteados, el resumen lo avisa y ofrece `Save as incomplete`. | `status: completed` → en el teléfono `updateSlotStatus(done)` + `onWorkoutCompleted`. |
| `End workout` antes del final, con algo registrado | `Save as incomplete` / `Discard` / `Keep going` (mismo set que `_handleBack` menos `REPEAT FROM START`). | `status: incomplete` → `onWorkoutIncomplete` → resume slot. |
| `End workout` sin nada registrado y sin segmento corriendo | Descarta sin preguntar (igual que el teléfono: `!hasAnyReps && !isSegmentRunning`). | Nada. |
| `Discard` | Confirmación. | Nada; se borra la sesión activa. |

`Repeat from start` y "repeat this workout" **no** están en el reloj v1; el payload reserva `repeat: false` (§6.4) para sumarlo sin cambiar el esquema.

### 5.7 Elapsed de segmentos y totales

- `elapsedSec` = `(segmentPausedAt ?: now) − segmentStartedAt`, calculado **contra el reloj de pared al momento del Done**, nunca desde el último tick (pitfall ya resuelto en el teléfono, `_segmentElapsed`).
- Segmento por tiempo que corrió hasta el final: `performed = elapsedSec = prescribed` (como `_catchUp`).
- `End segment now` en segmento por tiempo: `performed = segundos transcurridos` (como `END EARLY`).
- Segmento nunca arrancado: `elapsedSec = null`.
- Fuerza: no hay elapsed por paso; la duración total es `finishedAt − startedAt` del workout.

### 5.8 Unidades

- Todo se guarda y se envía en **metros y segundos** (como `workout_steps`).
- El reloj formatea con el mismo algoritmo que `formatDistance(meters, units)` y lee `units` del snapshot (`settings.units` del teléfono). Antes del primer snapshot: métrico.

### 5.9 Tabla de equivalencias teléfono ↔ reloj

| Teléfono (UI → evento) | Reloj (gesto) | Evento del reducer del reloj |
|---|---|---|
| Dashboard START → `WorkoutStarted(week, day, column, slotId, resumeWorkoutId?)` | Home → START | `Started(nextUp from snapshot \| local position)` |
| Resume desde snapshot (`WorkoutRestored`) | Reabrir app / Ongoing Activity | `Restored(activeSessionRow)` |
| Tap en el contador → `RepAdded` | Tap en el área central (modo tap) | `RepAdded` |
| Botón − → `RepRemoved` | Undo (botón −) / corona hacia atrás | `RepRemoved` |
| `DONE` del set → `SetCompleted` (+ diálogo si 0 reps) | `Done` (o confirmar objetivo precargado) | `StepCompleted(performed)` |
| `+15 s` → `RestExtended(15)` | `+15 s` | `RestExtended(15)` |
| `NEXT SET` (sólo tras descanso base) → `RestSkipped` | Skip en descanso | `RestSkipped` (regla D6) |
| — (no expuesto) `StepSelected(i)` | BACK / SKIP | `StepSelected(i)` |
| `START`/`START SEGMENT` → `SegmentStarted` | START del segmento | `SegmentStarted` |
| Timer 1 s → `SegmentTicked` / `RestTicked` | Tick de UI (sólo interactivo) + alarmas | `Ticked(now)` (unificado) |
| `PAUSE`/`RESUME` → `SegmentPaused`/`SegmentResumed` | Pausa / reanudar | `SegmentPaused`/`SegmentResumed` |
| `DONE` distancia → `StepCompleted()` | `Done` | `StepCompleted()` |
| `END EARLY` → `StepCompleted(performed: elapsed)` | `End segment now` (menú) | `StepCompleted(performed: elapsed)` |
| `SAVE & FINISH` / `SAVE & EXIT` → `WorkoutSaved()` | `Save` / `Save as incomplete` | `Finished(status)` → transacción outbox |
| `REPEAT FROM START` → `WorkoutSaved(repeat: true)` | — (v1.1) | — |
| `DISCARD` → `WorkoutDiscarded` | `Discard` | `Discarded` |
| Home SKIP → `handleMissedSlot(skipped)` | — (v1.1 online) | — |
| Home ⋮ Repeat last workout → `repeatLastWorkout()` | — (teléfono) | — |
| Test inicial / ET / final → `/test` | Pantalla de gate | — |

---

## 6. Arquitectura standalone + sync

### 6.1 Vista general

```
┌──────────────────────────── RELOJ (Wear OS, Kotlin) ─────────────────────────────┐
│                                                                                  │
│  assets/plans/*.json (copia build-time)      Room: konatus_wear.db               │
│  plans_index.json (sha256 por plan)          ┌──────────────┐ ┌───────────────┐  │
│          │                                   │ snapshot (1) │ │ local_position│  │
│          ▼                                   └──────────────┘ └───────────────┘  │
│   PlanRepository ──► PlanDay ──► SessionReducer ◄──► active_session (1 fila)     │
│      (kotlinx.serialization)       (puro, espejo        │                        │
│                                    de WorkoutBloc)      ▼ al terminar (tx)       │
│   Compose for Wear UI ◄── StateFlow ──┘           outbox (N filas, UUID)         │
│   Ongoing Activity + FGS + alarmas                      │                        │
│                                                         ▼                        │
│   WearSyncWorker / KonatusWatchListenerService ◄──── Data Layer ───────┐         │
└────────────────────────────────────────────────────────────────────────┼─────────┘
                                 BT / Wi-Fi / cloud (Play services)      │
┌────────────────────────── TELÉFONO (Android) ──────────────────────────┼─────────┐
│  Kotlin (android/app/src/main/kotlin/com/apanizza/pushups_tracker/wear/)│        │
│   KonatusWearListenerService (WearableListenerService) ◄──────────────┘          │
│     ├─ escribe filesDir/wear/inbox/<sessionId>.json (atómico)                    │
│     ├─ publica /konatus/v1/ack (received)                                        │
│     └─ re-publica filesDir/wear/snapshot.json si el reloj pide sync              │
│   WearBridge (MethodChannel "com.apanizza.konatus/wear")                         │
│        ▲  getPendingResults / markApplied / publishSnapshot / status             │
│ ───────┼──────────────────────── Flutter / Dart ──────────────────────────────── │
│   WearSyncService (lib/services/, nuevo)                                         │
│     ├─ al arrancar y en AppLifecycleState.resumed: drena inbox                   │
│     ├─ WorkoutRecorder (extraído de WorkoutBloc._onSaved) → Drift                │
│     ├─ ProgressionService / RescheduleEngine (sin cambios de reglas)             │
│     └─ tras cada rebuildSchedule: arma snapshot → publishSnapshot                │
│   Drift (schema v5: workouts.client_uuid UNIQUE, workouts.source)                │
└──────────────────────────────────────────────────────────────────────────────────┘
```

Principios:

1. **El teléfono es la fuente de verdad** de `plan_states`, `scheduled_slots`, `tests` y del historial. El reloj nunca escribe la DB del teléfono "directo": manda **resultados** (hechos ocurridos) y el teléfono decide qué hacen con la progresión.
2. **El reloj es autónomo para ejecutar**: con un snapshot y los planes bundleados puede correr la sesión del día y, offline, **predecir** las siguientes con un port de `RoutingEngine.routeWorkoutCompletion`. Esa posición local es **provisional** hasta que el teléfono la confirma con un snapshot nuevo.
3. **Los planes no viajan por el Data Layer.** Se bundlean en ambos APK desde la misma carpeta; el snapshot sólo lleva hashes para detectar *drift*.
4. **Nada depende de que la app Flutter esté corriendo** para *recibir*: el listener nativo persiste y acusa recibo. *Aplicar* sí requiere abrir la app (sin `FlutterEngine` headless en v1).

### 6.2 Requisitos de identidad: mismo `applicationId` y misma firma

El Data Layer **sólo** comunica apps con el mismo package name **y** el mismo certificado de firma en el teléfono y el reloj.

- `applicationId = "com.apanizza.pushups_tracker"` en el módulo Wear (no `com.apanizza.konatus`; el nombre visible "Konatus" va en `android:label`).
- Firma: hoy el APK del teléfono (release y OTA de GitHub) sale firmado con `~/.android/debug.keystore` (SHA-256 `98:77:DB:FC:…:1B:1B:7B`). **El APK del reloj tiene que firmarse con ese mismo keystore.** Consecuencias:
  - Si se pierde o regenera el debug keystore de la Mac, se rompen **a la vez** las OTA del teléfono y el sync con el reloj. → hacer backup del keystore *ya* (tarea F0).
  - Pasar a un keystore de release (`android/key.properties`, ya soportado por `build.gradle.kts`) cambia el cert: requiere reinstalar el teléfono (se pierde la DB local, salvo export) y reinstalar el reloj. [Decisión abierta D2].
- `versionCode` del reloj independiente del teléfono [Supuesto]; el protocolo se versiona aparte (`/konatus/v1/…`).

**En criollo (para Ale):** para que el reloj y el teléfono se hablen, Android exige que las dos apps sean "la misma app": mismo `applicationId` y firmadas con el mismo certificado. Hoy el APK del teléfono está firmado con la **debug key** que creó Android Studio en esta Mac; si firmamos el reloj con esa misma clave, se sincronizan sin tocar la app del teléfono. Riesgo: si ese archivo (`~/.android/debug.keystore`) se pierde, se cortan a la vez las actualizaciones del teléfono y el sync → **backup en F0**. La alternativa es crear una clave de release definitiva, pero cambia la firma: hay que desinstalar/reinstalar Konatus en el teléfono y se pierde la base local (salvo export, y no hay import todavía). Recomendación: seguir con la debug key + backup; migrar a release sólo si algún día se publica en Play.

### 6.3 Paths del Data Layer

Todo bajo el prefijo **`/konatus/v1/`**. Un cambio incompatible crea `/konatus/v2/` y ambos lados pueden escuchar las dos durante una transición.

| Path | Tipo | Dirección | Contenido | Ciclo de vida |
|---|---|---|---|---|
| `/konatus/v1/snapshot` | DataItem (`PutDataMapRequest`, `setUrgent()`) | teléfono → reloj | DataMap: `schema:Int`, `rev:Long`, `json:String` (Snapshot, §6.4) | Uno solo, se sobreescribe. Persiste en la red Wear: un reloj recién instalado lo lee con `getDataItems`. |
| `/konatus/v1/result/<sessionId>` | DataItem urgente | reloj → teléfono | DataMap: `schema:Int`, `sessionId:String`, `seq:Long`, `json:String` (SessionResult) | Lo crea el reloj; **lo borra el reloj** al recibir ack `applied` o `rejected`. Mientras exista, Play services lo reentrega en cada reconexión. |
| `/konatus/v1/ack` | DataItem urgente | teléfono → reloj | DataMap: `schema`, `json:String` = `{received:[uuid…], applied:[{sessionId, outcome, reason?}…], at}` (ventana de los últimos 50) | Se sobreescribe. |
| `/konatus/v1/sync-request` | Message (`MessageClient`) | reloj → teléfono | bytes: `{watchAppVersion, plansHashes, outboxCount}` | Fire-and-forget; el listener del teléfono responde re-publicando snapshot y ack desde disco. |
| `/konatus/v1/ping` | Message | ambos | vacío | Diagnóstico de conectividad (pantalla de sync status). |

Capabilities (`res/values/wear.xml`): teléfono declara `konatus_phone_v1`; reloj declara `konatus_watch_v1`. El reloj usa `CapabilityClient` para saber si hay un nodo con la app del teléfono instalada (distinto de "hay un teléfono emparejado").

Límites y reglas:

- Límite duro del payload de un DataItem/Message: **~100 KB**. Presupuesto del protocolo: snapshot < 8 KB, resultado < 6 KB (18 segmentos × ~200 B), ack < 4 KB. **Prohibido** mandar planes, voz o historial por Data Layer (el 5K solo pesa 52 KB; además no hace falta).
- El DataMap transporta un **JSON** (kotlinx.serialization en el reloj; `org.json`/kotlinx en el listener del teléfono; `dart:convert` en Flutter) en vez de DataMaps anidados: un esquema, tres lenguajes, menos código.
- `setUrgent()` en todos los DataItems (sin él, la entrega puede demorarse hasta ~30 min).

### 6.4 Esquemas

**Snapshot** (teléfono → reloj). Lo arma Flutter con datos que ya existen (`plan_states`, primer slot pending, `AppSettings.units`, versión de la app).

```json
{
  "schema": 1,
  "rev": 1765300000123,
  "generatedAt": "2026-12-10T18:00:00-03:00",
  "phoneAppVersion": "1.2.0+6",
  "plans": { "pushups_100": "sha256:…", "pullups_50": "sha256:…", "couch_to_5k": "sha256:…" },
  "activePlan": {
    "planId": "pushups_100",
    "status": "active",
    "currentWeek": 3, "currentDay": 1, "currentColumn": 2,
    "pendingTest": null,
    "completedAt": null
  },
  "nextUp": {
    "kind": "workout",
    "slotId": 412,
    "dueAt": "2026-12-11T18:00:00-03:00",
    "week": 3, "day": 1, "column": 2,
    "resumeWorkoutId": null,
    "resumePerformed": null,
    "steps": [ {"index":0,"unit":"reps","prescribed":10,"isPlus":false,"pace":null}, "…" ],
    "restSeconds": 90
  },
  "settings": { "units": "metric", "haptics": true },
  "applied": ["3f0c…", "9a1e…"]
}
```

- `rev`: epoch ms del teléfono al publicar; el reloj ignora snapshots con `rev` ≤ al guardado.
- `activePlan = null` si no hay plan activo (todos pausados / onboarding sin plan).
- `nextUp.kind` ∈ `workout | exhaustion | final_test` (mismo vocabulario que `scheduled_slots.kind`); `null` si no hay slots (plan completado).
- `nextUp.steps`: el día **ya resuelto** por el teléfono (`Plan.planFor`). Es la "verdad" de esa sesión aunque el plan del reloj tenga drift. `resumePerformed`: lista de `performed` por `stepIndex` cuando `resumeWorkoutId != null` (lo que hoy hace `_openPreview` con `getStepsForWorkout`).
- `plans`: SHA-256 de los **bytes** de cada asset, calculado en Kotlin (ver §6.8).
- `applied`: últimos UUIDs aplicados (redundancia con `/ack`, para que un snapshot solo alcance para limpiar el outbox).

**SessionResult** (reloj → teléfono). Mapea campo a campo a `workouts` + `workout_steps`.

```json
{
  "schema": 1,
  "sessionId": "8d6c2c3e-…",
  "seq": 17,
  "source": "wear",
  "watchAppVersion": "0.1.0+1",
  "planId": "pushups_100",
  "planHash": "sha256:…",
  "base": { "snapshotRev": 1765300000123, "week": 3, "day": 1, "column": 2,
            "slotId": 412, "resumeWorkoutId": null, "provisional": false },
  "week": 3, "day": 1, "column": 2,
  "status": "completed",
  "repeat": false,
  "startedAt": "2026-12-10T18:02:11-03:00",
  "finishedAt": "2026-12-10T18:14:40-03:00",
  "steps": [
    {"index":0,"unit":"reps","prescribed":10,"isPlus":false,"pace":null,
     "performed":10,"restExtendedSec":0,"elapsedSec":null}
  ]
}
```

- `status` ∈ `completed | incomplete` (nunca `abandoned`: eso lo decide el teléfono).
- `base.provisional = true` cuando la sesión arrancó desde una posición predicha offline (no del snapshot).
- `column`: en planes sin columnas (5K) va **`1`**, igual que hoy en el teléfono: `workouts.column` es `NOT NULL`, el dashboard pasa `currentColumn ?? 1` (`_openSlot`) y el Bloc guarda `day.column ?? event.column` (`PlanDay.column` es `null` en planes sin columnas).
- `seq`: contador monotónico del reloj, desempata `startedAt` iguales.

### 6.5 Secuencias

**(a) Handshake / sync-on-connect**

```
Reloj                               Play services                   Teléfono (listener nativo)        Flutter
  │ app abre / CapabilityChanged / reconexión                          │                               │
  │── getDataItems(/konatus/v1/snapshot) ──►│                          │                               │
  │◄─ snapshot persistido (si existe) ──────│                          │                               │
  │── send /sync-request {hashes,outbox} ──►│── onMessageReceived ────►│                               │
  │                                         │                          │ lee filesDir/wear/snapshot.json│
  │                                         │◄── putDataItem snapshot ─│ (si cambió) + re-put /ack      │
  │◄── onDataChanged(snapshot, ack) ────────│                          │                               │
  │ guarda snapshot (rev mayor), limpia outbox por ack                 │                               │
  │ re-put de resultados pendientes (no-op si ya existen)              │                               │
```

**(b) Resultado de una sesión**

```
Reloj                                Teléfono: KonatusWearListenerService         Flutter: WearSyncService
 Finished(status) ──tx Room──► outbox[pending]
 putDataItem /result/<id> (urgent) ─────► onDataChanged
 outbox[sent]                             ├ escribe inbox/<id>.json (tmp + rename)
                                          └ put /ack {received:[id]}
 onDataChanged(/ack) ◄───────────────────┘
 outbox[received] → UI: "Open Konatus on your phone to apply"
                                                    … Ale abre la app (o vuelve a foreground) …
                                                                                main() / resumed:
                                                        getPendingResults() ◄──────┤
                                                        ──── [results] ───────────►│ por cada uno (orden startedAt, seq):
                                                                                   │  WorkoutRecorder.apply(result) (tx Drift)
                                                        markApplied(id, outcome) ◄─┤
                                          borra inbox/<id>.json, put /ack {applied:[{id,outcome}]}
                                                                                   │ rebuildSchedule → snapshot nuevo
                                                        publishSnapshot(json) ◄────┤
                                          escribe snapshot.json + put /snapshot
 onDataChanged(ack, snapshot) ◄──────────┘
 outbox[applied] → deleteDataItems(/result/<id>) → borra fila tras 7 días
 local_position = snapshot.activePlan (descarta lo provisional)
```

**(c) Teléfono ausente o app del teléfono sin instalar**

| Situación | Qué ve el reloj | Qué pasa con los datos |
|---|---|---|
| Teléfono apagado / fuera de alcance / BT off | `Phone not reachable · 2 sessions waiting` | DataItems quedan en el reloj; Play services los entrega al reconectar (BT, Wi-Fi o cloud si ambos tienen internet y la misma cuenta). |
| Teléfono alcanzable, app Flutter cerrada | `Delivered · open Konatus on your phone to apply` | El listener nativo despierta (lo arranca Play services), persiste en inbox y manda ack `received`. Se aplica al abrir. |
| Teléfono sin la app con `konatus_phone_v1` (APK viejo sin listener) | `Update Konatus on your phone` | Nada se pierde; los DataItems esperan. |
| Firma distinta | Nunca llega nada; `CapabilityClient` no ve `konatus_phone_v1` | Detectable en F0; síntoma: `Phone app not found` con el teléfono emparejado. |

### 6.6 Puente del lado teléfono

Archivos propuestos (no existen hoy):

| Archivo | Rol |
|---|---|
| `pushups_tracker/android/app/src/main/kotlin/com/apanizza/pushups_tracker/wear/KonatusWearListenerService.kt` | `WearableListenerService`. `onDataChanged` para `/konatus/v1/result/*` → inbox + ack `received`. `onMessageReceived` para `/sync-request` y `/ping`. **No toca la DB de Drift ni arranca Flutter.** |
| `…/wear/WearInbox.kt` | `filesDir/wear/inbox/<sessionId>.json`, escritura atómica (tmp + `renameTo`). Idempotente por nombre de archivo. |
| `…/wear/WearSnapshotStore.kt` | `filesDir/wear/snapshot.json` (último snapshot que publicó Flutter) + `ack.json`. Permite responder al reloj sin Flutter. |
| `…/wear/WearBridge.kt` + registro en `MainActivity.configureFlutterEngine` | `MethodChannel("com.apanizza.konatus/wear")`: `getPendingResults() → List<String>`, `markApplied(sessionId, outcome, reason?)`, `publishSnapshot(json)`, `getStatus() → {nodes, capability, lastAckAt}`, `planHashes() → Map`. |
| `AndroidManifest.xml` | `<service android:name=".wear.KonatusWearListenerService" android:exported="true">` con intent-filters `com.google.android.gms.wearable.DATA_CHANGED` y `MESSAGE_RECEIVED`, `android:scheme="wear" android:host="*" android:pathPrefix="/konatus/v1/"`. |
| `android/app/build.gradle.kts` | `implementation("com.google.android.gms:play-services-wearable:…")`. |
| `pushups_tracker/android/app/src/main/res/values/wear.xml` | `android_wear_capabilities` = `konatus_phone_v1`. |
| `pushups_tracker/lib/services/wear_sync_service.dart` | Drena inbox, aplica, publica snapshot. Se llama en `main()` después de armar servicios, en `AppLifecycleState.resumed` (el dashboard ya recarga ahí) y al final de `RescheduleEngine.rebuildSchedule` (todas las mutaciones de posición pasan por ahí: completar, incompleto, skip, undo skip, repeat, tests, activar/pausar plan). |
| `pushups_tracker/lib/services/workout_recorder.dart` | **Extracción** de la persistencia de `WorkoutBloc._onSaved` (slot ad-hoc, insert/update workout + steps, `updateSlotStatus`, llamada a progresión) para que el Bloc y los resultados del reloj usen **el mismo código**. Refactor sin cambio de comportamiento, cubierto por los tests existentes (`workout_bloc_test.dart`, `repeat_workout_test.dart`, `run_mode_test.dart`). |
| `lib/data/database.dart` → **schema v5** | `workouts.client_uuid TEXT NULL UNIQUE` y `workouts.source TEXT NOT NULL DEFAULT 'phone'`. Migración aditiva `from < 5` + test de fixture v4 → v5 (receta de `migration_test.dart`). [Decisión abierta D3: alternativa sin migración = ledger en `SharedPreferences`, menos robusta porque no es atómica con el insert]. |

Por qué este diseño ("snapshot durable que Flutter escribe, cola que Flutter aplica"):

- La lógica de progresión (routing, gates, backlog, FK de slots, `repeatWorkout`) es Dart y tiene ~170 tests. **Duplicarla en Kotlin en el teléfono sería la peor fuente de bugs.**
- Un `FlutterEngine` headless desde el listener es posible pero frágil (inicialización de plugins, Drift abierto por dos isolates, notificaciones). v1 lo evita: recibir es nativo, aplicar es Flutter en foreground.
- Costo aceptado: un resultado del reloj **no avanza el plan hasta que Ale abre la app del teléfono**. Mientras tanto el reloj sigue con su posición provisional, así que el uso real no se bloquea.

### 6.7 Aplicación de un resultado e idempotencia (lado teléfono)

`WorkoutRecorder.applyWatchResult(result)` dentro de **una** transacción Drift:

1. **Dedupe:** si existe `workouts.client_uuid = sessionId` → outcome `duplicate` (ack `applied`, no-op).
2. **Validación:** `planId` conocido por `PlanRepository`; `steps` no vacío; `unit` coherente con el plan; `week/day` existen. Si falla → `rejected(reason)`; el JSON se conserva en `filesDir/wear/rejected/` para diagnóstico.
3. **Drift de plan:** si `planHash` ≠ hash local del plan, se registra igual (los pasos vienen con `prescribed` explícito) y se marca `conflict: plan_drift` en el outcome.
4. **Persistencia:** igual que `_onSaved`:
   - si `base.resumeWorkoutId` existe y ese workout sigue `incomplete` → update de esa fila y sus steps por `stepIndex`;
   - si no, insert en `workouts` (`source='wear'`, `client_uuid`, `startedAt/finishedAt` del reloj) + `workout_steps`;
   - slot: `base.slotId` si sigue `pending` y coincide `(week, day)`; si no, slot ad-hoc (como hoy cuando `slotId == null`).
5. **Progresión — sólo si la base coincide:** `activePlan.planId == result.planId` **y** `(currentWeek, currentDay) == (base.week, base.day)` **y** `pendingTest == null`.
   - `completed` → `updateSlotStatus(done)` + `onWorkoutCompleted(week, day, column)`.
   - `incomplete` → `onWorkoutIncomplete(slotId)`.
   - outcome `applied`.
6. **Si la base no coincide** → el workout queda en el historial **sin mover la posición** → outcome `recorded_only` (+ motivo: `position_moved`, `plan_switched`, `test_pending`). Home del teléfono muestra un banner `A workout from your watch was saved to history but didn't advance your plan (W3·D2)`. [Decisión abierta D8: ¿ofrecer "aplicar igual" en ese banner?]
7. Al cerrar la transacción: `markApplied(sessionId, outcome)` → ack; `rebuildSchedule` (ya invocado por la progresión) → snapshot nuevo.

Orden: los resultados pendientes se aplican ordenados por `(startedAt, seq)`. Como cada sesión offline del reloj lleva `base` = la posición provisional en la que arrancó, una cadena W3·D1 → W3·D2 → W3·D3 se aplica en orden y cada base coincide con la posición que dejó la anterior.

### 6.8 Conflictos y casos borde

| Caso | Resolución |
|---|---|
| Mismo día hecho en el teléfono y en el reloj | El primero que se aplica avanza; el otro llega con base vieja → `recorded_only`. Nunca hay doble avance. |
| Ale cambia de plan en el teléfono con resultados pendientes del plan anterior | `plan_switched` → `recorded_only` en el historial de **su** `planId` (respetando el pitfall "toda query filtra por `planId`"). |
| Skip/undo skip en el teléfono | No mueven la posición (sólo fechas de slots) → la base sigue coincidiendo, el resultado aplica. |
| `repeatLastWorkout` / `repeatWorkout` en el teléfono | Mueven la posición hacia atrás → un resultado con base posterior queda `recorded_only`. |
| Resultado duplicado (reentrega, reinstalación del reloj que re-sube) | `client_uuid` UNIQUE → `duplicate`. |
| El reloj se borra/reinstala con outbox sin enviar | Se pierde lo no entregado. Mitigación: los DataItems ya enviados viven en la red Wear hasta el ack. [Riesgo aceptado]. |
| Snapshot nuevo llega **durante** una sesión en el reloj | No se interrumpe la sesión. Al terminar, si `snapshot.activePlan` ya no coincide con la base, el resumen avisa `Your plan changed on the phone; this will be saved to history`. |
| Snapshot con `rev` menor (teléfono con reloj atrasado/adelantado) | Se descarta si `rev` ≤ guardado. Si Ale reinstala el teléfono (rev arranca de nuevo pero epoch ms sigue creciendo) no hay problema. [Supuesto: el reloj del sistema del teléfono no retrocede]. |
| Drift de planes (hash distinto) | El reloj corre **sólo** la sesión `nextUp.steps` del snapshot (autoritativa). No predice sesiones offline siguientes con su plan bundleado; tras esa sesión muestra `Sync with your phone to continue` y `Update the watch app`. |
| Plan del snapshot inexistente en el reloj (plan nuevo en el teléfono) | Igual que drift: sólo `nextUp.steps`; aviso de actualizar el reloj. |
| Sesión en curso en el teléfono (`SessionStore` con snapshot) y otra en el reloj | v1 no hay lock. El snapshot incluye `phoneSessionActive: bool` [campo opcional, v1.1] para avisar. |
| Zona horaria / DST | Timestamps ISO-8601 con offset en el protocolo; Drift guarda `DateTime`. |

Detección de drift: hash SHA-256 de los **bytes del asset**. En el reloj se calcula en build (tarea Gradle que genera `plans_index.json`). En el teléfono se calcula en Kotlin (`WearBridge.planHashes()` con `FlutterLoader.getLookupKeyForAsset("assets/plans/<file>")` + `AssetManager` + `MessageDigest`), así Dart no necesita sumar el paquete `crypto`. Ambos APK copian los archivos **del mismo directorio** (`pushups_tracker/assets/plans/`), así que el drift sólo aparece con versiones desparejas.

### 6.9 Comandos online (v1.1, no v1)

Para `Skip slot` y `Repeat` desde el reloj: Message `/konatus/v1/command` con `{commandId, type: "skip_slot" | "repeat_last", slotId?}`, **sólo si hay nodo alcanzable y app del teléfono abierta o capaz de aplicar** (con el diseño v1, eso exige que Flutter esté vivo → por eso queda afuera de v1).

### 6.10 Primer arranque sin sync

Sin snapshot, el reloj **no sabe**: qué plan está activo, en qué semana/día/columna está Ale (la columna sale del test inicial que se hace en el teléfono), si hay un test pendiente, ni si hay un incompleto para retomar. Arrancar "Week 1 · Day 1" adivinando generaría resultados que el teléfono tendría que tirar a `recorded_only`. Por eso:

```
┌─────────────────────────┐
│        KONATUS          │
│  Open Konatus on your   │
│  phone to link this     │
│  watch.                 │
│  ○ Phone: not found     │
│  [ Retry ]              │
└─────────────────────────┘
```

- Hace `getDataItems(/konatus/v1/snapshot)` (si el teléfono ya publicó alguna vez, el snapshot aparece aunque el teléfono esté lejos, porque los DataItems se replican) y manda `/sync-request`.
- Estado de conexión por `NodeClient` + `CapabilityClient`: `No phone paired` / `Phone app not found (update or reinstall Konatus on the phone)` / `Waiting for phone…`.
- [Decisión abierta D9: un modo "Quick workout" libre (elegir plan/semana/día) sin snapshot. Recomendación: no en v1.]

---

## 7. Conteo de reps

### 7.1 Contexto físico (importante)

En flexiones **las dos manos están apoyadas en el piso** y en dominadas **las dos manos están en la barra**: tocar el reloj **durante** el set es incómodo (flexiones) o imposible (dominadas). El teléfono resuelve esto con el teléfono en el piso (tap con la nariz/pecho); el reloj no puede. Por eso la entrada manual del reloj tiene dos modos y el default importa. [Decisión abierta D4].

### 7.2 v1: entrada manual (método primario)

| Modo | Cómo | Para |
|---|---|---|
| **Contador en vivo** (default en flexiones) | Toda el área central es un target de tap (≥ 70 % del diámetro), `+1` con háptica corta (≈ 15–30 ms, como `_vibrate(30)` del teléfono), número grande con cifras tabulares; botón `−` (undo, ≥ 48 dp) y corona hacia atrás = `RepRemoved`. `Done` aparte, abajo. | Flexiones de rodillas, inclinadas, o quien prefiera tocar entre reps. Es el modo que cumple literalmente "contar las reps en el reloj". |
| **Confirmar objetivo** (default en dominadas) | Al terminar el set, la pantalla muestra el número precargado = `prescribed` (`7` o `9+`). Un tap en `Done` lo confirma (`StepCompleted(performed: 7)`). La **corona/bisel** ajusta ±1 antes de confirmar (en `isPlus` el ajuste natural es hacia arriba). | Dominadas (manos en la barra) y cualquier set donde no se quiera tocar la pantalla en el medio. |

Reglas comunes: el contador nunca baja de 0; `Done` con 0 pide confirmación; el modo se elige en ajustes del reloj y se recuerda (DataStore). El ajuste fino usa la corona/bisel cuando el modelo lo tiene; en un Galaxy Watch 6/7 estándar (sin bisel físico) se usan los botones `+`/`−` en pantalla. La corona usa `onRotaryScrollEvent` con umbral para que un roce no cambie el número; háptica de "detent" por cada paso.

### 7.3 v2 / spike: auto-conteo con acelerómetro + giroscopio (no asumido)

**Estado: experimental. No se implementa en v1 ni se promete.** F0 sólo junta datos para decidir.

**En criollo:** es un experimento aparte de 1 día: grabar los sensores del reloj mientras hacés flexiones/dominadas para ver si se pueden contar solas, sin tocar la pantalla. No entra en la v1 ni cambia la app; sirve sólo para decidir si vale la pena en v2. Si no interesa, se posterga y no bloquea nada.

- **Hipótesis de señal:** en flexiones la muñeca casi no se traslada (mano fija), pero el **antebrazo cambia de inclinación** respecto de la gravedad al bajar/subir el cuerpo → señal en el ángulo de pitch (acelerómetro filtrado) y en la velocidad angular de un eje (giroscopio). En dominadas la mano está fija en la barra y el antebrazo rota al flexionar el codo → señal similar, posiblemente más clara. Amplitud esperada baja → riesgo alto.
- **Muestreo:** acelerómetro y giroscopio a **50 Hz** (`SENSOR_DELAY_GAME`, ~20 ms), con *batching* (`maxReportLatencyUs`) para no despertar la CPU por muestra. >200 Hz requeriría `HIGH_SAMPLING_RATE_SENSORS` y no aporta para movimientos de ~0.5–2 Hz.
- **Pipeline:** (1) estimación de gravedad con filtro pasa-bajos (o fusión complementaria acc+gyro) → ángulo de pitch/roll; (2) eje dominante por PCA sobre una ventana de 2–3 s; (3) pasa-banda 0.3–3 Hz (Butterworth 2.º orden); (4) detección de picos con prominencia mínima, distancia mínima entre picos ≥ 0.6 s y histéresis; (5) gating: sólo contar con el set "armado" (después de `Start set`) y con varianza por encima de un umbral (descarta reposo).
- **Calibración:** las primeras 2–3 reps del primer set de cada exercise fijan amplitud y período; se guardan por `planId` en el reloj.
- **Métricas de aceptación (para pasar de spike a feature):** dataset ≥ 30 sets por ejercicio con ground truth (contador manual de un tercero o video), en ≥ 2 sesiones/días distintos:
  - precisión de reps detectadas ≥ 0.95 y recall ≥ 0.95 por set agregado;
  - error absoluto por set ≤ 1 rep en ≥ 90 % de los sets y nunca > 2;
  - 0 reps contadas en ≥ 95 % de ventanas de "descanso con movimiento" (caminar, tomar agua, acomodarse);
  - latencia de cada conteo ≤ 1 s (para feedback háptico por rep);
  - batería: ≤ 1 punto porcentual extra por sesión de 15 min.
- **Riesgos de falsos positivos en flexiones:** acomodar manos, mirar el reloj (la propia muñeca girada para ver la pantalla es un pico), temblor al final de un set al fallo, reps parciales (¿cuentan?), transición plancha → rodillas. En dominadas: balanceo (kipping, aunque el plan pide strict), agarre/re-agarre, bajar de la barra.
- **UX si algún día entra:** el auto-conteo **propone**, el usuario **confirma** en la misma pantalla de "Confirmar objetivo" (el número precargado pasa a ser el detectado). Nunca guarda sin confirmación.

---

## 8. UX del reloj

### 8.1 Principios

- **No es la UI del teléfono achicada.** Una decisión por pantalla, un número protagonista, una acción primaria.
- Pantalla redonda primero (también se ve bien en cuadrada): contenido en el círculo inscrito, progreso **en el borde** (arco), `TimeText` arriba.
- Paleta Aurora para OLED: fondo **`#000000`** (negro real: ahorra batería y funde el bisel; `#0A0E14` del teléfono queda para superficies/cards), `surfaceContainer` `#121926`, texto `#E8EDF6` / `#9AA6BC`, primario `#5CD6F5`. El **gradiente violeta→cyan→mint sólo en lo que avanza**: botón primario (`Start`, `Done`, `Next set`) y arco de progreso de la sesión. Pace: walk `#4FE0A0`, jog `#5CD6F5`, run `#FF6B81` (mismos que `PaceStyle`), **siempre con texto/ícono** (no sólo color). Warning `#FFB86B` para estados de sync/gate. Sin tema claro en el reloj (Wear es dark-only; el toggle System/Light/Dark del teléfono no aplica).
- Tipografía: cifras tabulares grandes (contador/timer ~ display 40–56 sp en un reloj de 1.4"), labels en mayúsculas pequeñas como el teléfono.

### 8.2 Mapa de navegación

```
           ┌──────────────┐  sin snapshot   ┌────────────┐
  launch ─►│   Router     ├────────────────►│  Link/Sync │
           └──────┬───────┘                 └────────────┘
                  │ sesión activa → directo a la pantalla de la sesión
                  ▼
           ┌──────────────┐ gate  ┌───────────────────────┐
           │ Home/Next Up ├──────►│ Gate: continue on phone│
           └──┬────────┬──┘       └───────────────────────┘
       START  │        │ scroll ↓: Sync status · Settings
              ▼        
   ┌───────────────────── Sesión (swipe-to-dismiss OFF) ─────────────────────┐
   │  Fuerza:  Set ──Done──► Rest ──(0 s / Skip)──► Set … ──último──► Summary  │
   │  Run:     Segment(ready) ─Start─► Segment(running ⇄ paused) ─► … Summary │
   │  Menú de sesión (long-press / botón ⋯): Back · Skip · End segment now ·  │
   │                                       End workout                        │
   └──────────────────────────────────────────────────────────────────────────┘
                                                Summary ── Save ──► Home
```

### 8.3 Home / Next Up

```
        ╭───── 18:02 ─────╮
     ╱   ONE HUNDRED PUSHUPS ╲
    │     Week 3 · Day 2      │
    │     Column 2 · 11-20    │
    │   10 · 12 · 7 · 7 · 9+  │
    │   ╭───────────────────╮ │
    │   │       START       │ │  ← gradiente
     ╲  ╰───────────────────╯╱
        ✓ Synced 3 min ago
```
- Debajo (scroll con corona, `ScalingLazyColumn`): `Resume session` si hay una en curso; `Sync status`; `Settings` (modo de conteo, hápticas).
- Si la posición es provisional (sesiones offline sin aplicar): chip `Offline · 2 to sync`.

### 8.4 Set de fuerza

```
        ╭───── SET 2 / 5 ──╮     ← arco exterior: 5 segmentos, 1 lleno
     ╱                      ╲
    │          7            │    ← número grande (contador o precargado)
    │        of 12          │       "12+" si isPlus
    │   ‹            ›      │    ← Back / Skip (48 dp, en 8 y 4 en punto)
     ╲      [ DONE ]        ╱    ← gradiente
        ╰──────────────────╯
```
- Modo contador: tap en el centro = +1; `−` aparece arriba del número tras el primer tap.
- Modo confirmar: el número ya muestra `12`; se ajusta con corona/bisel si existe, si no con `+`/`−` en pantalla.

### 8.5 Descanso

```
        ╭── REST ──────────╮     ← arco que se vacía (wall clock)
    │        1:12           │
    │   Next: Set 3 · 7     │
    │  [ +15 s ]  [ SKIP ]  │    ← SKIP deshabilitado/countdown según D6
        ╰──────────────────╯
```
- Al llegar a 0: háptica "rest over" (2 pulsos largos, ~400 ms como el teléfono) y transición automática al set siguiente.
- BACK desde el menú: vuelve al set recién hecho (§5.2).

### 8.6 Segmento de run

```
        ╭── 3 / 18 ────────╮     ← arco de la sesión + arco interno del segmento
    │        JOG            │    ← color del pace + ícono
    │        0:42           │    ← restante (timed) | transcurrido (distance)
    │     Next: 2:00 walk   │    | "Target 4.00 km" en distancia
    │  [ ❚❚ ]     [ DONE ]  │    ← DONE sólo en distancia; en timed: Pause
        ╰──────────────────╯
```
- Antes de arrancar: botón `START` grande. Últimos 3 s de un segmento timed: ticks hápticos (como `SegmentCue.countdown`). Cambio de segmento: patrón por pace entrante (ej. walk = 1 largo, jog = 2 cortos, run = 3 cortos) + vibración "advance" (~200 ms).
- `End segment now` y `Skip` viven en el menú, no en pantalla.

### 8.7 Resumen

`Workout complete · 45 reps · 5/5 sets` o `Intervals · 18/18 · 34:12`; lista corta de pasos con `skipped` marcados; estado de sync del resultado; botón `Save` (o `Save as incomplete`). Tras guardar: `Saved on watch · syncing…` y vuelve a Home mostrando el próximo día **provisional** (o el gate).

### 8.8 Gate / sync status

| Estado | Copy (UI en inglés, D10) |
|---|---|
| `pendingTest` ET1–ET3 | `Exhaustion test due — continue on your phone` |
| `pendingTest == 'final'` o ruta local `final_test` | `Final test due — continue on your phone` |
| `completed` | `Plan complete! Pick your next plan on your phone` |
| `activePlan == null` | `No active plan — choose one on your phone` |
| Resultados `received` sin aplicar | `Open Konatus on your phone to apply 2 workouts` |
| Phone no alcanzable | `Phone not reachable · 2 waiting` |
| Drift | `Update the watch app to keep training offline` |

### 8.9 Ongoing Activity, ambient, background

- **Foreground service** mientras hay una sesión activa, con notificación + **Ongoing Activity** (`OngoingActivity.Builder`, ícono estático, `touchIntent` a la sesión, status `Set 2/5` / `Rest 1:12` / `Jog 0:42`). Tipo de FGS: con `targetSdk ≥ 34` es obligatorio declararlo; candidatos `health` (exige además uno de `ACTIVITY_RECOGNITION` / `BODY_SENSORS` / `HIGH_SAMPLING_RATE_SENSORS`) o `specialUse`. **Se decide en el spike F0** según lo que acepte la versión de Wear OS del reloj de Ale.
- **Alarmas exactas** (`AlarmManager.setExactAndAllowWhileIdle` / `setAlarmClock`) a `restEndsAt` y a cada fin de segmento timed: disparan la háptica aunque el proceso muera; al abrir, el reducer hace catch-up por reloj de pared (mismo patrón que `_scheduleRestAlert` / `_scheduleSegmentAlerts` del teléfono).
- **Ambient** (`AmbientLifecycleObserver`): fondo negro, texto/contornos finos en gris claro, sin gradientes ni rellenos, sin segundos que cambian. En vez de un countdown por segundo, muestra la **hora de fin**: `Rest ends 18:14:30`, `Jog until 18:20:00`; en distancia: `Jog · 4.00 km · started 18:02`. Burn-in protection: desplazamiento de píxeles del sistema + nada blanco sólido grande.
- Sin `wakelock` permanente: pantalla interactiva sólo cuando Ale la mira (wrist-up) o con un toque.

### 8.10 Hápticas (resumen)

| Evento | Patrón |
|---|---|
| +1 rep | click corto (15–30 ms) |
| Set done | 1 pulso medio |
| Rest over | 2 pulsos largos (~400 ms) |
| Últimos 3 s de segmento | tick por segundo |
| Cambio de segmento | patrón por pace (walk/jog/run) |
| Sesión completa | patrón largo distintivo |
| Error / acción no permitida | doble click corto |

Hápticas desactivables (ajuste del reloj; el snapshot trae `settings.haptics` del teléfono como default). [Supuesto: hoy `settings.haptics` existe en `AppSettings` (`_kHaptics = 'settings.haptics'`); usarlo como default es razonable, no obligatorio].

### 8.11 Accesibilidad

- Targets ≥ 48 dp; primario ≥ 52 dp de alto; contador en vivo ≥ 70 % del diámetro.
- Respeta `fontScale`; los números grandes se achican antes de cortarse (`autoSize`).
- `contentDescription` y `semantics` en todos los controles (`Set 2 of 5, 7 of 12 reps`); TalkBack navegable.
- El pace nunca sólo por color (texto `WALK/JOG/RUN` + ícono).
- Contraste ≥ 4.5:1 (primario `#5CD6F5` sobre negro cumple).
- Todo lo que vibra tiene equivalente visual.

### 8.12 Batería

Objetivos (medidos en F7, `adb shell dumpsys batterystats`):

- Sesión de fuerza de 15 min: ≤ 4 %.
- Sesión de intervalos de 35 min con pantalla mayormente en ambient: ≤ 8 %.
- Idle sin sesión: impacto no medible (sin servicios ni alarmas fuera de sesión; el listener sólo despierta con eventos del Data Layer).

---

## 9. Seguridad y privacidad

- Los datos no salen del par teléfono–reloj salvo el *relay* cloud del Data Layer (cifrado, cuenta de Google de Ale).
- `android:allowBackup` del reloj: `false` para evitar restaurar un outbox viejo que reaparezca [Supuesto razonable].
- El listener del teléfono valida esquema y tamaño antes de escribir en inbox (rechaza > 64 KB).

---

## 10. Build, firma e instalación (resumen; detalle en el plan)

- Proyecto Gradle independiente en **`/Users/apanizza/pushups-tracker/wear/`** (raíz del repo, al lado de `pushups_tracker/`) para no mezclarlo con el tooling de Flutter. Tarea Gradle `copyPlans` desde `../pushups_tracker/assets/plans/` + generación de `plans_index.json` con SHA-256. [Decisión abierta D12: alternativamente un módulo `:wear` dentro de `pushups_tracker/android/`].
- Firma: `signingConfig` apuntando a `~/.android/debug.keystore` (o al mismo `key.properties` si D2 cambia). Verificar con `apksigner verify --print-certs` que ambos APK den `98:77:DB:FC…`.
- Instalación del reloj: `adb` por Wi-Fi (Wear OS → Developer options → Wireless debugging → `adb pair` + `adb connect`), `adb install -r konatus-wear-vX.Y.Z.apk`.
- El APK del teléfono tiene que incluir el listener y el MethodChannel (release del teléfono nueva).

---

## 11. Riesgos

| Riesgo | Prob. | Impacto | Mitigación |
|---|---|---|---|
| Data Layer no conecta teléfono sideloaded ↔ reloj sideloaded (firma/paquete/Play services) | Media | Bloqueante | Spike F0 antes de escribir producto. |
| Pérdida del debug keystore | Baja | Alto (OTA + sync) | Backup cifrado en F0; documentar fingerprint. |
| Divergencia del reducer Kotlin vs `WorkoutBloc` | Media | Medio | Fixtures de paridad JSON corridas en Dart y Kotlin en CI local. |
| FGS/ongoing activity rechazado por tipo en Wear OS 5+ | Media | Medio | F0 prueba `health` vs `specialUse`. |
| OEM (Samsung) mata procesos / restringe alarmas | Media | Medio | Alarmas exactas + catch-up por reloj de pared (no depende de que el proceso viva). |
| Resultados recibidos pero no aplicados por días (Ale no abre la app) | Media | Bajo | Posición provisional en el reloj; aviso; v2: headless/WorkManager. |
| Contar reps en el reloj resulta incómodo | Alta | Medio | Default por ejercicio: contador en vivo en flexiones, confirmar objetivo en dominadas (D4). |
| Auto-conteo no alcanza métricas | Alta | Bajo (es v2) | Spike con criterio de corte explícito. |
| Drift de planes entre APKs | Baja | Medio | Hash + `nextUp.steps` autoritativo. |
| Migración Drift v5 rompe upgrades | Baja | Alto | Test de fixture v4 → v5 (pitfalls del skill). |

---

## 12. Glosario

- **Snapshot:** estado mínimo que el teléfono publica para el reloj (§6.4).
- **Outbox:** cola local del reloj con resultados de sesiones hasta su ack `applied`.
- **Inbox:** cola durable del teléfono (archivos) con resultados recibidos y no aplicados.
- **Base:** posición desde la que arrancó una sesión del reloj; decide si un resultado avanza el plan.
- **Posición provisional:** la que el reloj predice offline; la reemplaza el siguiente snapshot.
- **Gate:** punto de la progresión que requiere el teléfono (ET1–ET3, final, plan completo).

---

## 13. Decisiones abiertas para Ale

| ID | Pregunta | Recomendación |
|---|---|---|
| **D1** | ¿Qué reloj (marca/modelo) y qué versión de Wear OS? ¿Forma redonda? | **Resuelto (2026-12-09):** Galaxy Watch 6/7, Wear OS 6.0, redondo. `minSdk 30` sobra; el bisel físico sólo existe en el 6 Classic, así que el ajuste fino necesita `+`/`−` en pantalla como fallback. |
| **D2** | ¿Aceptás que reloj y teléfono compartan `applicationId` y **la debug key actual** (`98:77…`)? ¿O migramos ya a un keystore de release (implica reinstalar el teléfono y perder la DB local salvo export)? | **Resuelto (2026-12-09):** sí, seguir con la debug key actual + backup; no migrar a release key por ahora. |
| **D3** | ¿Ok la migración Drift v5 (`workouts.client_uuid` + `workouts.source`) para idempotencia? | Sí (atómica con el insert). |
| **D4** | Método de conteo por defecto: ¿"Confirmar objetivo + corona" o "Contador en vivo con tap"? | **Resuelto (2026-12-09):** ambos modos. Tap/contador en vivo como primario (default en flexiones) y confirmar objetivo como alternativa (default en dominadas); intercambiables en ajustes. |
| **D5** | ¿Auto-conteo por sensores vale un spike de 2–3 días en F0, o se posterga entero? | **Resuelto (2026-12-09):** sí, hacer la captura de datos en F0 (1 día) y decidir con números; el auto-conteo en producto sigue siendo v2. |
| **D6** | Saltear descanso: ¿misma regla que el teléfono (sólo tras el descanso base) o libre en el reloj? | Misma regla (paridad). |
| **D7** | SKIP de un set con taps registrados: ¿conservar los taps o limpiarlos? | Confirmar y conservar (lo que hace el reducer). |
| **D8** | Resultado `recorded_only`: ¿alcanza con el banner o querés un "apply anyway"? | Banner en v1; "apply anyway" en v1.1 si molesta. |
| **D9** | ¿Modo "Quick workout" sin snapshot (elegir plan/semana/día en el reloj)? | No en v1. |
| **D10** | Idioma de la UI del reloj: la decisión vigente es UI en inglés; ¿se mantiene en el reloj? | **Resuelto (2026-12-09):** inglés. |
| **D11** | ¿Actualización del reloj desde GitHub releases (asset `konatus-wear-…apk`) o alcanza `adb`? | `adb` en v1; publicar el APK del reloj como asset para tenerlo versionado. |
| **D12** | Ubicación del código: proyecto `wear/` en la raíz del repo o módulo dentro de `pushups_tracker/android/`? | **Resuelto (2026-12-09):** `wear/` en la raíz (proyecto Gradle separado; no mezcla tooling de Flutter). |
| **D13** | Gates en el reloj (ET1–ET3 y final como "max reps") en v2? | Sí, es el siguiente paso natural; requiere que el teléfono aplique tests remotos. |
| **D14** | Sync: ¿te alcanza BT/Wi-Fi automático de Play services, o necesitás que funcione también con el teléfono sin internet y lejos (sólo BT)? | Lo automático alcanza; F0 mide latencia BT vs Wi-Fi. |
| **D15** | ¿Skip slot / Repeat desde el reloj (comandos online, v1.1)? | v1.1, sólo con teléfono alcanzable. |
