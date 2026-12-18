# Konatus Watch — spec v2 (companion de un solo workout)

> Estado: **vigente** · reescrito 2026-12-17 a partir de las decisiones de Ale.
> Reemplaza el borrador standalone del 2026-12-09 (reloj con todos los planes, routing local y outbox de varias sesiones).
> Documento hermano: [`implementation-plan.md`](implementation-plan.md).
> Diseño de pantallas: [`design/astra-watch-screens.html`](design/astra-watch-screens.html) + [`design/astra-watch-screens-notes.md`](design/astra-watch-screens-notes.md).

---

## 0. Resumen

App Wear OS nativa (Kotlin + Compose for Wear OS) para el Galaxy Watch de Ale, **companion de Konatus**:

- El teléfono copia al reloj **un solo workout**: el actual/siguiente del plan activo.
- El reloj lo ejecuta completo, con **todos sus intervalos** y los **anuncios de voz de Dalia solo para ese workout**.
- Al terminar, el reloj **guarda el resultado localmente**. Cuando reconecta, lo sincroniza con el teléfono; el teléfono lo aplica, avanza la progresión y copia el **siguiente workout**. Recién entonces el reloj borra el anterior.
- En el reloj hay **un workout a la vez**. Si termina sin teléfono, queda esperando el próximo; no predice ni ejecuta sesiones siguientes por su cuenta.
- v1 corre **solo workouts de intervalos de running** (hoy `couch_to_5k`); el modelo es genérico para cualquier workout de intervalos que el teléfono resuelva más adelante. Fuerza (flexiones/dominadas) queda fuera de v1.

---

## 1. Decisiones de Ale (2026-12-17)

| Tema | Decisión |
|---|---|
| Alcance v1 | Solo intervalos de running (`couch_to_5k`). Eventualmente cualquier workout; el reloj recibe el workout ya resuelto y solo ejecuta el intervalo correspondiente. |
| Anuncios | **Voz de Dalia** (clips pre-grabados del pack existente) reproducida por el reloj, con salida por **audio Bluetooth**. Solo los anuncios del workout que está en el reloj. |
| Modelo de sync | Un solo workout copiado al reloj; al finalizar se guarda y se sincroniza; el teléfono manda el siguiente y el reloj borra el hecho. |
| Repeat | Repite **el tramo anterior** (no reinicia el actual). |
| Cancel | Botón **Cancel** en la pantalla de pausa. Detiene todo, **borra el progreso** y ofrece **Start over** (empezar de nuevo desde el principio) o **Not today** (dejarlo para otro día). |
| Plan | Reemplazar el borrador standalone por este alcance. |
| UI | Inglés para los labels de la UI (decisión D10 previa); los clips de voz son en español (Dalia). |
| Identidad | Mismo `applicationId` (`com.apanizza.pushups_tracker`) y misma firma que Konatus (debug key actual + backup; D2 previa). |
| Diseño / código | Diseño de pantallas generado con GPT-6.3 Astra (archivo en `design/`); implementación a cargo de Claude Opus. |

---

## 2. Flujo de producto

1. **Teléfono → reloj.** Cuando Konatus tiene un `nextUp` de intervalos de running, publica un `WorkoutPayload` (semana, día, columna, `slotId`, pasos ya resueltos con pace/duración/distancia, y la clave de voz de cada paso).
2. **Ready/Home.** El reloj muestra título, `Week W · Day D`, resumen (`18 intervals · 34 min`) y **START**. Si no hay workout, muestra el estado vacío/sync.
3. **Running.** El reloj muestra el tramo actual (`3 / 18`), pace (`WALK` / `JOG` / `RUN` con ícono y color), cuenta regresiva grande (o objetivo/tiempo en tramos por distancia), próximo tramo y controles **Repeat previous**, **Pause**, **Skip**.
4. **Transiciones.** Los tramos por tiempo encadenan solos contra reloj de pared; los cambios de tramo disparan el clip de voz de Dalia correspondiente (solo claves de este workout) y háptica.
5. **Pausa.** Congela el tramo; controles **Resume** y **Cancel**.
6. **Cancel.** Confirmación `Cancel workout? / Progress will be deleted` con **Start over**, **Not today** y **Keep paused**.
7. **Fin.** Al completar el último tramo (o saltearlo), el reloj guarda el `SessionResult` en una transacción local y muestra `Workout complete` / `Saved · syncing…`.
8. **Sync.** Al reconectar, el reloj manda el resultado; el teléfono lo aplica (idempotente), avanza la progresión y publica el **siguiente workout** (o un estado gate/sin workout). El reloj recién ahí reemplaza/borra el workout terminado.
9. **Sin teléfono al terminar.** El resultado queda en el reloj y la pantalla queda en `Saved · syncing…` / `Waiting for phone`; no se puede iniciar otro workout hasta recibir el próximo.

---

## 3. Controles y semántica

### 3.1 Start / Pause / Resume

- **START** (Ready) inicia el tramo 0 y arranca su reloj.
- **Pause** congela el tramo actual: guarda el restante y lo pausa contra reloj de pared. **Resume** lo reanuda descontando el tiempo pausado.
- El estado de sesión activa se persiste para sobrevivir a un kill/reboot; al volver se restaura con catch-up.

### 3.2 Skip

- Avanza al tramo siguiente sin registrar tiempo de finalización.
- El tramo salteado queda `skipped` (`performed = null`) en el resultado; si estaba a medio correr, no se registra su tiempo.
- En el último tramo, Skip lo marca como salteado y pasa al resumen/fin.

### 3.3 Repeat previous

- Disponible en Running cuando el tramo actual es `i > 0`; deshabilitado en `i == 0`.
- Al pulsarlo: se vuelve al tramo **`i - 1`**, se reinicia su reloj desde cero y se anuncia su voz como al inicio de un tramo.
- Al terminar ese tramo repetido, la sesión sigue normalmente hacia **`i`** (el tramo que se estaba corriendo) y luego el resto.
- El tramo repetido suma su tiempo real a `elapsedSec` y su `repeatCount`; el resultado lo informa. El teléfono guarda el tiempo real (y puede ignorar `repeatCount` si no tiene columna).

### 3.4 Cancel (solo dentro de Pause)

`Cancel` abre la confirmación:

| Opción | Resultado |
|---|---|
| **Keep paused** | Vuelve a Paused sin tocar nada. |
| **Start over** | Detiene todo, **borra el progreso** de la sesión y reinicia el mismo workout desde el tramo 0 (inicia Running de nuevo). |
| **Not today** | Detiene todo, **borra el progreso**, no encola resultado y vuelve a Ready/Home. El workout copiado queda disponible para reintentar otro día; si el teléfono publica un workout nuevo, reemplaza al actual. |

- Cancel **no** se muestra mientras está corriendo: hay que pausar primero.
- Cancel no marca el workout como completado en el teléfono; si el workout sigue pendiente en el teléfono, el mismo `nextUp` puede volver a copiarse.

### 3.5 Tramos por distancia

- No hay GPS ni medición de distancia (decisión vigente de Konatus). En v1 los únicos pasos por distancia están en la semana 12 de `couch_to_5k` (3 días).
- En running, un tramo por distancia muestra el **objetivo** (ej. `4.00 km` / `2.49 mi`) y el tiempo transcurrido, **no** una barra de distancia recorrida.
- Para cerrarlo hace falta un `Done`: se recomienda que el control derecho cambie de **Skip** a **Done** cuando el tramo actual es por distancia (el mockup de Astra mostraba una barra de progreso de distancia que no es realizable sin GPS; **no** implementar ese dato). [Decisión abierta D16: confirmar Done en el slot de Skip vs. otro gesto.]

### 3.6 Fin de sesión

- Al completar el último tramo, el resultado se guarda automáticamente (transacción local) con `status: completed`.
- No hay cierre manual intermedio en v1: salir es Cancel/Pause. Un workout con tramos salteados igual se guarda como `completed` con esos pasos en `performed = null`.
- El resultado se conserva hasta que el teléfono confirme que lo aplicó (`applied`/`duplicate`/`rejected`/`recorded_only`). El reloj no lo borra antes del ack.

---

## 4. Anuncios de voz

- Clips existentes en `pushups_tracker/assets/voice/` (voz de **Dalia**, español). Para v1 se bundlean en el reloj solo los clips de `couch_to_5k` + `fixed|complete`: **18 clips, ~290 KB** (medido; el pack completo son 375 clips / ~11 MB).
- Cada paso del `WorkoutPayload` trae su `voiceKey` (esquema `planId|week|day|column|stepIndex`); el reloj reproduce el clip al iniciar cada tramo, al repetir un tramo y al completar el workout.
- La reproducción usa `MediaPlayer`/`SoundPool` con atributos de **media/speech**; Android rutea el audio al **dispositivo Bluetooth conectado** (auriculares/parlante) si existe. Si no hay Bluetooth, se usa el altavoz del reloj (comportamiento estándar de Android; [verificar en F0]).
- Solo se disparan claves del workout cargado en el reloj; no se anuncian otros días/planes.
- Audio focus: transitorio (tomar foco y liberarlo al terminar el clip; preferencia a confirmar en F0 si conviene ducking o pausa de música).

---

## 5. Arquitectura

```
TELÉFONO (Konatus Flutter + Kotlin nativo)
  Flutter: WearSyncService ──► construye WorkoutPayload del nextUp (run intervals)
     ▲                                   │
     │ apply result + rebuildSchedule    ▼ putDataItem /konatus/v1/workout
  WorkoutRecorder (Drift v5) ◄── WearBridge / WearableListenerService ◄── Data Layer
                                        │
RELOJ (Wear OS, Kotlin + Compose)       │
  KonatusWatchListenerService ◄── /workout, /ack
  WatchRepository/SessionReducer ──► UI Compose + voz + FGS/alarmas
     └── resultado local: /result/<sessionId>
```

- **El teléfono sigue siendo la fuente de verdad** de planes, progresión, calendario y tests.
- **El reloj no parsea planes, no conoce routing ni progresión**: recibe pasos resueltos y solo ejecuta, guarda y sincroniza.
- **Data Layer:** mismo package + misma firma obligatorios (`Wearable Data Layer`). Paths bajo `/konatus/v1/`:
  - `workout` (DataItem urgente, teléfono→reloj): `WorkoutPayload`.
  - `result/<sessionId>` (DataItem urgente, reloj→teléfono): `SessionResult`.
  - `ack` (DataItem urgente, teléfono→reloj): últimos `received`/`applied`/`rejected` + `workoutRev` vigente.
  - `sync-request` (Message, reloj→teléfono): pide re-publicar workout y ack.
  - Capabilities: teléfono `konatus_phone_v1`; reloj `konatus_watch_v1`.
- **Límites:** DataItem/Message ~100 KB; el workout y el resultado pesan pocos KB; los clips de voz no viajan (bundleados en v1).

### 5.1 `WorkoutPayload` (teléfono → reloj)

```json
{
  "schema": 1,
  "rev": 1765300000123,
  "workoutId": "slot-412-w3d1",
  "kind": "interval_workout",
  "planId": "couch_to_5k",
  "week": 3, "day": 1, "column": 1, "slotId": 412,
  "title": "Couch to 5K",
  "subtitle": "Week 3 · Day 1",
  "summary": "18 intervals · 34 min",
  "steps": [
    {"index": 0, "type": "segment", "pace": "walk", "durationSec": 300,
     "distanceM": null, "voiceKey": "couch_to_5k|3|0|0|0", "notes": "Warm-up"}
  ]
}
```

- `kind`: `interval_workout` | `gate` | `none`. Para `gate`/`none` el reloj no muestra START (mensaje `Continue in Konatus on your phone` / `No workout`).
- `steps`: el día ya resuelto por `Plan.planFor(week, day, column)`; `durationSec` o `distanceM`, exactamente uno; `column` = 1 en planes sin columnas (como el teléfono).
- `rev`: epoch ms del teléfono; el reloj ignora payloads con `rev` ≤ al guardado.
- `voiceKey` se calcula desde `planId|week|day|column|stepIndex`; si el clip no existe, el reloj sigue sin voz (no falla).

### 5.2 `SessionResult` (reloj → teléfono)

```json
{
  "schema": 1,
  "sessionId": "uuid-v4",
  "workoutId": "slot-412-w3d1",
  "planId": "couch_to_5k",
  "watchAppVersion": "0.1.0+1",
  "base": {"rev": 1765300000123, "week": 3, "day": 1, "column": 1, "slotId": 412},
  "status": "completed",
  "startedAt": "2026-12-17T18:02:11-03:00",
  "finishedAt": "2026-12-17T18:14:40-03:00",
  "steps": [
    {"index": 0, "unit": "seconds", "prescribed": 300, "performed": 300,
     "elapsedSec": 300, "skipped": false, "repeatCount": 0}
  ]
}
```

- `status`: `completed` (v1 solo completed; `incomplete`/cancel no se envían).
- `unit`: `seconds` | `meters`; en distancia `performed` = metros objetivo al pulsar Done; `elapsedSec` = tiempo real.
- Tramo salteado: `performed = null`, `elapsedSec = null`, `skipped = true`.
- Tramo repetido: `elapsedSec` suma el tiempo real de todas las pasadas; `repeatCount` ≥ 1.
- `client_uuid = sessionId` para idempotencia en el teléfono.

### 5.3 Aplicación en el teléfono

- El listener nativo del teléfono recibe `/result/*` aunque la app Flutter esté cerrada, escribe `filesDir/wear/inbox/<sessionId>.json` (atómico) y publica ack `received`.
- Al arrancar/resumir Konatus, `WearSyncService` drena el inbox en orden `(startedAt, sessionId)`:
  - dedupe por `workouts.client_uuid` → `duplicate` si ya existe;
  - valida plan/pasos; aplica con el mismo `WorkoutRecorder` extraído de `WorkoutBloc._onSaved` (Drift v5: `client_uuid`, `source='wear'`);
  - si la base coincide con la posición activa (`planId`, `week`, `day`, `pendingTest == null`): `updateSlotStatus(done)` + `onWorkoutCompleted` (o `onWorkoutIncomplete` si viniera incomplete);
  - si no coincide: guarda el workout en historial y devuelve `recorded_only` (sin mover la posición);
  - `rebuildSchedule()` siempre termina publicando el `WorkoutPayload` del nuevo `nextUp` (o `gate`/`none`).
- No se necesita `Snapshot` con plan states ni hashes de planes: el reloj no bundlea planes.

### 5.4 Cuándo se publica un workout

`WearSyncService.publishCurrentWorkout()` se llama al arrancar/resumir la app y al final de `rebuildSchedule()` (activar plan, completar, skip, repetir, tests, etc.). Resuelve:
- si el plan activo es `run_intervals` y el `nextUp` es un workout → `WorkoutPayload` con pasos resueltos;
- si el `nextUp` es `exhaustion`/`final_test`, no hay plan activo o el plan no es de intervalos → `kind: gate` o `none`.

---

## 6. Reloj: estados, persistencia y UI

### 6.1 Estado de sesión

- Máquina de estados pura en Kotlin (`:core`) con reloj inyectable:
  - `WorkoutSession`: payload + `status` (`ready|running|paused|completed`) + `currentIndex` + tiempos (`segmentStartedAt`, `segmentEndsAt`, `pausedRemainingSec`) + registros por paso (`performed`, `elapsedSec`, `skipped`, `repeatCount`).
  - Eventos: `Start`, `Tick(now)`, `Pause`, `Resume`, `Skip`, `RepeatPrevious`, `CancelConfirmed(StartOver|NotToday)`, `Restore(now)`.
- Tiempos siempre contra **reloj de pared**; el tick solo refresca pantalla.
- Persistencia de sesión activa (para kill/reboot) y del `SessionResult`/outbox (hasta ack) en almacenamiento local atómico (Room o archivo JSON atómico; recomendado Room con transacción de finalización).
- Alarmas exactas / FGS para transiciones con pantalla apagada y anuncios (a validar en F0; reutilizar patrón de `~/hermes-watch` / plan anterior).

### 6.2 UI (basada en el diseño de Astra)

Archivo de diseño: [`design/astra-watch-screens.html`](design/astra-watch-screens.html) (8 mockups: Ready, Running walk/jog/distance, Paused, Cancel, Complete, Empty).

- Pantalla redonda, fondo `#000000`, safe area ~192 dp; tema Aurora: texto `#E8EDF6`, muted `#9AA6BC`, primary `#5CD6F5`, walk `#4FE0A0`, jog `#5CD6F5`, run `#FF6B81`, warning `#FFB86B`, gradiente `#8B6CFF → #3CC8F5 → #6AF0C8` solo en acción primaria/arco de progreso.
- **Ready/Home:** título, `Week W · Day D`, resumen, START grande, estado de sync/voz.
- **Running:** `índice / total`, pace con 1/2/3 chevrons + color, número grande (countdown o target/tiempo), `Next · ...`, arco de progreso del tramo actual, controles inferiores: Repeat previous (izq., deshabilitado en tramo 0), Pause (centro), Skip / Done (der.).
- **Paused:** `PAUSED`, tramo actual y tiempo congelado, **Resume** primario y **Cancel** secundario.
- **Cancel confirmation:** `Cancel workout?`, `Progress will be deleted`, Start over / Not today / Keep paused.
- **Complete:** `Workout complete`, total de intervalos/tiempo y `Saved · syncing…`; luego espera al teléfono.
- **Empty/Waiting:** `No workout` + `Open Konatus on your phone to send a workout` / `Waiting for phone`.
- Accesibilidad: targets ≥ 48 dp, pace nunca solo por color (label + chevrons), números tabulares; sin pantallas de config en v1.

### 6.3 Anuncios en el reloj

- Clips bundleados `couch_to_5k` + `fixed|complete` (v1). Reproducir al entrar al tramo, al repetir el anterior y al completar; no anunciar durante pausa/cancel.
- Reproducción local en el reloj, sin teléfono; ruteo a Bluetooth por el sistema (ver §4).

---

## 7. Fuera de alcance v1

- Fuerza (flexiones/dominadas), conteo de reps, descansos de fuerza, tests (ET/final/inicial), onboarding, picker de planes, historial, progreso, edición de plan/schedule.
- Varios workouts/cola de sesiones offline en el reloj; predicción de próxima sesión; skip de slot / repeat last / repeat from start desde el reloj.
- GPS, ritmo, FC, Health Services.
- Auto-conteo por sensores, tiles/complications, watch face, notificaciones propias.
- Voz sintética runtime: se usan los clips pre-grabados existentes.
- iOS/watchOS.

---

## 8. Riesgos y decisiones abiertas

| ID | Tema | Nota / recomendación |
|---|---|---|
| D16 | Segmentos por distancia (semana 12 5K): cómo cerrarlos. | No hay GPS. Recomendado: control derecho `Done` en lugar de `Skip` cuando `unit=meters`; confirmar. El mockup de Astra con `320 m of 400 m` no se implementa como progreso real. |
| D17 | `Not today` y teléfono. | No encola resultado; el workout queda en Ready/Home. Si el teléfono lo sigue teniendo como `nextUp`, puede re-publicarlo; “intentar otro día” real requiere cambiar/saltar el slot en el teléfono. Confirmar si se quiere un comando online en v1.1. |
| D18 | Audio sin Bluetooth conectado. | Fallback al altavoz del reloj o silenciar; validar ruteo real en F0 con auriculares BT. |
| D19 | Cancel con progreso hecho. | Siempre pide confirmación; Start over y Not today borran progreso; no se envía nada al teléfono. |
| D20 | Repeat en el resultado. | `elapsedSec` real acumulado + `repeatCount`; confirmar que el teléfono acepta `elapsedSec > prescribed` en pasos por tiempo. |

Riesgos técnicos:

- Data Layer con apps sideload (mismo package/firma) y Play services: probar en F0 antes del producto.
- Audio Bluetooth desde una app Wear OS (foco, ruteo, latencia) y reproducción con pantalla apagada: probar en el reloj real en F0.
- Alarmas exactas / FGS en Wear OS 6 y Samsung: validar tipo y catch-up por reloj de pared.
- Resultados offline: sin teléfono no hay siguiente workout; aceptado por el modelo de un solo workout.
- Firma: perder `~/.android/debug.keystore` rompe a la vez OTA del teléfono y sync; backup local ya en `~/konatus-key-backup/`, falta copia off-machine.
