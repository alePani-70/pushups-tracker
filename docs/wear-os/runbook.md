# Konatus Watch — runbook de instalación, prueba y diagnóstico (F4)

Cubre F4: instalar las dos apps (teléfono + reloj) con la misma firma, emparejar, correr el
guion de pruebas de punta a punta y diagnosticar cuando algo no llega. Referencias:
[`spec.md`](spec.md) §5 (protocolo), [`implementation-plan.md`](implementation-plan.md) §F4,
`wear/README.md` (build del reloj).

Todo lo que sigue asume esta Mac y el SDK en `~/Library/Android/sdk`:

```bash
export ANDROID_HOME=~/Library/Android/sdk
export ADB=$HOME/Library/Android/sdk/platform-tools/adb
export PATH=/opt/homebrew/opt/openjdk@21/bin:$PATH
```

## 0. Qué se instala y con qué firma

- **Teléfono**: `com.apanizza.pushups_tracker` (Konatus `>= 1.2.0`, la que trae el puente F3).
- **Reloj**: `com.apanizza.pushups_tracker` (Konatus Watch `0.1.0`, proyecto `wear/`).
- El Wearable Data Layer solo conecta apps con el **mismo `applicationId` y el mismo
  certificado**. Las dos releases se firman con `~/.android/debug.keystore`
  (SHA-256 `98:77:DB:FC:…:1B:1B:7B`). Verificalo siempre antes de instalar:

```bash
cd ~/pushups-tracker && wear/tool/verify_signing.sh
```

Si el teléfono ya tiene instalada una build con **otra** firma (p. ej. de antes de
2026-12-09), hay que desinstalar primero: eso borra la base Drift local (exportá un backup
JSON desde Settings → Data antes de hacerlo).

## 1. Compilar lo que se va a instalar

```bash
# Teléfono (desde pushups_tracker/)
cd ~/pushups-tracker/pushups_tracker
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
flutter analyze && flutter test
flutter build apk --release --target-platform=android-arm64

# Reloj (la release; para pruebas también sirve la debug)
cd ~/pushups-tracker/wear
./gradlew :core:test :app:assembleRelease
```

APKs:
- teléfono: `pushups_tracker/build/app/outputs/flutter-apk/app-release.apk`
- reloj: `wear/app/build/outputs/apk/release/app-release.apk` (y `.../debug/app-debug.apk`)

## 2. Instalar

### Teléfono (USB)

1. Activar Opciones de desarrollador → Depuración USB; conectar el cable; aceptar el dedo.
2. `$ADB devices` debe listarlo. Instalar:

```bash
$ADB install -r pushups_tracker/build/app/outputs/flutter-apk/app-release.apk
```

3. Abrir Konatus una vez (para que arranque el engine y se publique el próximo workout
   apenas haya plan activo con un día de 5K en el horizonte).

### Reloj (ADB por WiFi)

1. Reloj: Ajustes → Acerca del reloj → Información de software → tocar "Número de
   compilación" 7 veces → Opciones de desarrollador → **Depuración ADB** + **Depuración
   inalámbrica** (mismo WiFi que la Mac).
2. Emparejar (si nunca se emparejó; el código expira en ~1 min):

```bash
$ADB mdns services            # _adb-tls-pairing (puerto de pairing) y _adb-tls-connect
$ADB pair <ip>:<pairing-port> # y el código que muestra "Emparejar dispositivo nuevo"
$ADB connect <ip>:<connect-port>
```

3. Instalar:

```bash
$ADB -s <ip>:<connect-port> install -r wear/app/build/outputs/apk/release/app-release.apk
```

4. **Emparejar con el teléfono** (Galaxy Wearable) — necesario para que el Data Layer
   funcione; el reloj debe estar conectado al teléfono por Bluetooth aunque use WiFi.
5. El reloj se duerme y corta ADB (`offline` / `Host is down`); al despertarlo puede
   cambiar el puerto: re-leer `$ADB mdns services` y `$ADB connect` de nuevo. No hace falta
   re-emparejar.
6. Lanzar sin tocar la pantalla del reloj:

```bash
$ADB -s <dev> shell monkey -p com.apanizza.pushups_tracker -c android.intent.category.LAUNCHER 1
```

## 3. Guion de prueba F4 (mapeado a los Acceptance)

Con `$ADB logcat -s KonatusWatch` abierto (el mismo tag usan teléfono y reloj; al haber dos
dispositivos usá `$ADB -s <dev> logcat -s KonatusWatch` o filtralo por `-d`), ir en orden:

| # | Escenario | Cómo | Qué se espera (Acceptance) |
|---|---|---|---|
| F4-1a | Publicación inicial | Teléfono: plan `couch_to_5k` activo, próximo slot W1D1. Abrir el reloj. | El reloj muestra Ready con W1D1 (18 tramos). En el teléfono, Settings → About → tile "Konatus Watch" muestra el último `rev`. |
| F4-1b | Sesión completa | Reloj: START → correr los 18 tramos (o inyectar `quick` con el APK debug) → Complete. | El reloj muestra Saved · syncing… y vuelve a lista. El teléfono aplica el resultado: la posición avanza y el reloj pasa a W1D2 (o `gate` si el próximo es test). |
| F4-2a | Teléfono cerrado al terminar | Cerrar Konatus con swipe (recientes; **no** force-stop). Terminar un workout en el reloj. | El reloj queda en Saved · syncing…. Al abrir Konatus: aplica el resultado, avanza la posición y publica el siguiente en < 30 s. |
| F4-2b | Offline | Apagar BT/WiFi del reloj (o alejarlo). Terminar el workout. | El resultado queda en el outbox local; al reconectar se sincroniza solo (o al abrir la app del reloj). |
| F4-2c | Cancel | Pause → Cancel → Start over / Not today / Keep paused. | Start over arranca en el tramo 0; Not today vuelve a Ready sin resultado; Keep paused no cambia nada. Nunca hay Cancel mientras corre. |
| F4-2d | Muerte y reboot | Matar el proceso del reloj a mitad (`adb shell am kill com.apanizza.pushups_tracker`, o force-stop desde Ajustes). Reabrir; y probar reboot con resultado pendiente. | Restaura Running/Paused con catch-up por reloj de pared; el outbox sobrevive el reboot. |
| F4-2e | Distancia (semana 12) | Inyectar `w12d1` (APK debug) o llegar a W12D1. | El tramo de 4 km muestra objetivo + tiempo y se cierra con DONE (sin GPS, sin barra de distancia). |
| F4-2f | Gate | Plan con test inicial pendiente (`pendingTest != null`) o plan de fuerza activo. | El reloj muestra "continúa en el teléfono" (no arranca). |
| F4-3 | Campo | Ale sale a correr el 5K real solo con el reloj + auriculares BT, teléfono en casa. | Voz en cada transición, controles cómodos con la pantalla apagada, resultado aplicado al volver. Anotar fricciones. |
| F4-4 | Batería | Durante la sesión de ~35 min: `adb shell dumpsys batterystats --reset` al empezar y volver a leer al final. | Caída ≤ 8% atribuible a la app (ver §5). |

Datos del teléfono para mirar durante/después de las pruebas (solo build debug o `run-as`
con debuggable):

```bash
$ADB -s <phone> shell run-as com.apanizza.pushups_tracker ls -R files/wear
$ADB -s <phone> shell run-as com.apanizza.pushups_tracker cat files/wear/store.json
$ADB -s <watch> shell run-as com.apanizza.pushups_tracker ls -R files/   # Room + outbox
```

## 4. Diagnóstico rápido

| Síntoma | Dónde mirar |
|---|---|
| El reloj nunca sale de "Waiting for phone" | (1) ¿Teléfono y reloj emparejados por Bluetooth? (2) `verify_signing.sh` — firma distinta = el Data Layer no entrega nada; (3) teléfono con un plan de running activo y próximo slot (`couch_to_5k`); si no, el puente publica `gate`/`none` a propósito; (4) logcat `KonatusWear` en el teléfono (`publishWorkout failed`, `capability lookup failed`). |
| El resultado queda en "Saved · syncing…" para siempre | ¿Konatus abierto en el teléfono? El listener nativo solo guarda en el inbox; la app aplica al abrir/resumir. Mirá `files/wear/inbox/` (teléfono) y `konatus` logcat por `applyWatchResult`. |
| El resultado se aplica pero no llega el siguiente workout | Revisá `drainInbox`: publica forzado con `rev` mayor al terminar. Logcat `KonatusWear` del teléfono. Si el plan terminó, no hay siguiente: es `gate`/`none` correcto. |
| Pantalla Saved muestra "recorded_only" | El resultado es de una base que ya no coincide con la posición activa (p. ej. cambiaste de plan o la app no estaba al día): quedó en el historial sin mover la posición. Es el comportamiento esperado. |
| El reloj dice "rejected" | El payload no validó; el JSON crudo quedó en `files/wear/rejected/` del teléfono (revisarlo). |
| La voz no suena en el tramo | Ver la sección "Background cue checklist" de la skill `pushups-tracker-app` / `wear/README.md`; `adb -s <watch> logcat -s KonatusWatch` muestra `voice: request/focus/started/FAIL`. |
| El reloj no aparece en `adb devices` | Se durmió: despertarlo, `$ADB mdns services` y `$ADB connect` de nuevo. ¿Misma red WiFi? |

El reloj y el teléfono usan el mismo `applicationId`: instalarlos en el dispositivo
correcto (`-s <dev>`) siempre, o `adb` falla con `INSTALL_FAILED_UPDATE_INCOMPATIBLE` o
instala la app del teléfono en el reloj.

## 5. Batería (F4-4)

```bash
$ADB -s <watch> shell dumpsys batterystats --reset   # antes de la sesión
# ... sesión de ~35 minutos ...
$ADB -s <watch> shell dumpsys batterystats | grep -iE "Estimated power use|Uid u0a|com.apanizza" | head -20
```

Objetivo: ≤ 8% de la batería atribuible a la app en una sesión de 35 min con pantalla
apagada y BT. Si se pasa: revisar wake locks (el FGS debería soltar el wake lock al
terminar el clip), alarmas exactas y si el player retiene el AudioFocus.

## 6. Release de F4 (cuando el guion pase)

1. Teléfono: bump a `1.2.0+N` en `pushups_tracker/pubspec.yaml`, analyze+test, build release
   arm64, y publicar según `references/release-and-ota.md` de la skill `pushups-tracker-app`
   (asset `konatus-v1.2.0-arm64-v8a.apk`, tag `v1.2.0`).
2. Reloj: `./gradlew :app:assembleRelease`; renombrar a `konatus-wear-v0.1.0.apk` (sin
   `arm64-v8a` para que el updater del teléfono no lo elija); `verify_signing.sh`; adjuntar
   al mismo release de GitHub.
3. Actualizar la skill `pushups-tracker-app` (bugs encontrados en el campo) y este runbook.
