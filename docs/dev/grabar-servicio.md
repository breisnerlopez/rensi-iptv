# Grabar en segundo plano: el servicio «Grabando»

Pieza nativa de «Grabar». El servicio **no graba**: mantiene vivo el proceso de Rensi mientras el relevo
(`lib/playback/live_relay`, en su aislado de Dart) escribe el archivo. Archivos:

- `android/.../recording/RecordingService.kt` — servicio en primer plano y su aviso.
- `android/.../recording/RecordingPlugin.kt` — canal `info.breisner.rensi.iptv/recording`.
- `lib/services/recording_keep_alive.dart` — envoltorio Dart (`RecordingKeepAlive`).
- `lib/l10n/src/grabar-servicio/` — textos `rks_*` en los 10 idiomas.
- `test/services/recording_keep_alive_test.dart`.

## Tipo de servicio: `mediaPlayback`

La guía oficial de tipos (consultada el 2027-01-01,
<https://developer.android.com/develop/background-work/services/fgs/service-types#media>) describe `mediaPlayback`
como «Continue audio or video playback from the background. Support Digital Video Recording (DVR) functionality
on Android TV», sin requisitos en ejecución. Descartados:

- `dataSync`: 6 h de cada 24 desde Android 15 con `targetSdk` 35+ (aquí 36), compartidas además con las descargas
  y el emisor de casting, que ya lo usan (<https://developer.android.com/develop/background-work/services/fgs/timeout>).
  Una grabación larga se cortaría.
- `mediaProcessing`: mismo tope de 6 h y pensado para convertir archivos.
- `specialUse`: vale para todo, pero exige justificarlo en la revisión de Play; no hace falta habiendo un tipo que
  nombra el caso.

Permisos: `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_MEDIA_PLAYBACK`, `POST_NOTIFICATIONS` y `WAKE_LOCK` ya estaban
en el manifiesto; no se añade ninguno. El servicio implementa `onTimeout` por si una versión futura pusiera tope.

## El motor de Flutter y la actividad

`MainActivity` hereda de `AudioServiceActivity` (audio_service 0.18.18), cuyo `provideFlutterEngine` devuelve un
motor **compartido y en caché** (`audio_service_engine`). Con un motor dado por el anfitrión, `FlutterActivity` no
lo destruye al destruirse ella. Quien lo destruye es `AudioServicePlugin.disposeFlutterEngine`, que se llama desde
`AudioService.onDestroy`; y `AudioService` se destruye cuando nadie queda enlazado a él y no está arrancado, cosa
que pasa al poco de destruirse la actividad (`onDetachedFromActivity` → `disconnect()`), salvo que esté sonando algo
como servicio arrancado.

Por eso `RecordingService` **se enlaza a `AudioService` mientras dura la grabación**: el motor, el aislado principal
(`DvrService`) y el del relevo siguen vivos sin actividad. Al parar, se suelta; si no hay actividad, el motor se
destruye entonces y el proceso queda libre.

| Qué pasa mientras se graba | La grabación |
| --- | --- |
| INICIO, otra app delante, pantalla del teléfono apagada | sigue |
| ATRÁS hasta salir de Rensi (la actividad se destruye) | **sigue** (decisión de producto); al volver a abrir, la actividad nueva se engancha al mismo motor y el estado de Dart es el mismo |
| El sistema destruye la actividad en segundo plano | sigue |
| Quitar Rensi de Recientes | **se corta**: `stopWithTask` para el servicio, llega `lost` si Dart aún vive, y el motor se destruye después |
| «Detener» en el gestor de tareas del sistema | el servicio se para y llega `lost`; con Rensi en pantalla la grabación sigue sin protección, sin pantalla el motor se destruye |
| «Forzar detención», proceso matado, falta de memoria | se corta sin aviso; no queda aviso ni servicio |

Nada de esta tabla está probado en un aparato: sale de leer audio_service y el embebido de Flutter.

## Qué garantiza

- Mientras el servicio está en primer plano Android no congela ni mata el proceso por estar en segundo plano.
- `start` devuelve `true` solo cuando el servicio **confirma** que está en primer plano (espera hasta 5 s).
  `RecordingKeepAlive.isProtected` dice lo último que se sabe.
- Si el servicio termina sin pedirlo Dart, llega `lost` («protección perdida») y el envoltorio intenta levantarlo
  en cada latido (cada minuto), con el tiempo que ya lleva la grabación: ni el reloj del aviso ni el tope se ponen
  a cero. Solo lo conseguirá con Rensi en pantalla.
- Bloqueo parcial del procesador (con caducidad) y del wifi en alto rendimiento solo mientras dura el servicio; se
  sueltan en todas las salidas. Sin ellos, un teléfono con la pantalla apagada duerme el procesador o el wifi y el
  relevo perdería trozos. No se retiene la pantalla.
- Aviso fijo «Grabando» con reloj (lo lleva el sistema) y acción «Parar», canal de avisos propio
  (`rensi_recording`, importancia baja). **Nunca** lleva el nombre del canal ni del programa: no hay forma de
  pasárselo.
- Sin restos: `START_NOT_STICKY` y `stopWithTask`; si el proceso muere, Android quita el aviso y no lo vuelve a
  crear. Al nacer un motor el plugin para el servicio y borra el aviso que pudiera quedar, y al soltarse el motor
  también. Si Dart pasa 3 min sin latir, o late diciendo que no graba nada, el servicio se para. Tope de 12 h de
  grabación: pide parar y se para.
- «Parar» llega a Dart como `stopRequested`, también sin actividad (el motor sigue vivo). Si Dart no llama a
  `stop()` en 15 s, el servicio se para igual y llega `lost`.
- El servicio se arranca con `startService` (con Rensi delante no hace falta más), así que pararlo enseguida no
  puede cerrar la app; `startForegroundService` queda solo para Android 8–11 con la app detrás, y ese camino siempre
  intenta `startForeground` antes de parar.

## Qué NO garantiza

- No se puede **arrancar** con Rensi ya detrás en Android 12+ (`ForegroundServiceStartNotAllowedException`,
  <https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start>): `start` devuelve
  `false` y se reintenta solo en cada latido.
- No sobrevive a quitar Rensi de Recientes, a «Forzar detención», a quedarse sin memoria (un servicio en primer
  plano sube mucho la prioridad, no la hace absoluta) ni a ahorros de batería agresivos de algunos fabricantes.
- Con los avisos denegados (Android 13+) el servicio **funciona igual** y la grabación sigue en segundo plano; lo
  que se pierde es el aviso en el panel y su «Parar» (queda en el gestor de tareas del sistema:
  <https://developer.android.com/develop/ui/views/notifications/notification-permission#exemptions>).
- En Android TV los avisos no se ven: el servicio protege igual, pero «Parar» solo existe dentro de Rensi. Como
  salir con ATRÁS ya no corta la grabación, **Grabar debe avisar o preguntar al salir mientras graba** («Sigue
  grabando…»): en la TV es la única señal de que Rensi sigue trabajando.
- Con Rensi sin actividad, todo lo demás que corre en Dart también sigue vivo mientras dure la grabación. No se ha
  revisado cómo se porta el resto de la app en ese estado.

## Cómo lo engancha Grabar

```dart
const keep = RecordingKeepAlive();                    // inyectable: DvrService(keep: falso) en pruebas
keep.stopRequested.listen((_) => pararGrabacion());   // difusión; vale antes del primer start
keep.lost.listen((_) => avisar(loc.rks_not_kept));    // protección perdida; isProtected pasa a false
if (!await keep.askNotifications()) avisar(loc.rks_no_notice);   // al pulsar Grabar; en TV no pregunta
if (!await keep.start(count: 1)) avisar(loc.rks_not_kept);       // 0→1; true = servicio confirmado
await keep.update(count: 1, seconds: llevaSegundos);  // cada ~30 s; count 0 = stop
await keep.stop();                                    // al terminar; idempotente
```

`start` admite `seconds:` (lo que ya lleva la grabación) y devuelve `true` fuera de Android (no hay nada que
mantener). Los textos salen solos del idioma de Rensi.

## Guion de validación (sin ejecutar todavía)

Con la app QA, dejar abierto `adb logcat -s RENSI_QA_GRABAR` (sonda `sondas/SondaGrabar.kt`: escribe
`motor=vivo|libre servicio=si|no actividad=si|no` al destruirse la actividad y cada vez que algo cambia).
`dumpsys` = `adb shell dumpsys activity services <paquete>`.

Teléfono (Android 13+):

1. Instalación limpia. Abrir un canal y pulsar Grabar: aparece la petición de avisos; aceptar. En el panel, aviso
   «Grabando» con reloj, sin nombre de canal, con «Parar».
2. INICIO, otra app 5 min, pantalla apagada 5 min más. Volver: la grabación sigue y el archivo creció sin hueco.
3. **ATRÁS 10 min y reabrir.** Grabando, salir con ATRÁS: Rensi avisa de que sigue grabando; la sonda escribe
   `motor=vivo servicio=si actividad=no`. A los 10 min reabrir: la grabación figura en curso con su tiempo real y el
   archivo creció todo ese rato.
4. **Parar desde el aviso sin actividad.** Grabando, salir con ATRÁS y pulsar «Parar» en el aviso: desaparece en
   <15 s, la sonda escribe `motor=libre servicio=no actividad=no` y `dumpsys` no lista ningún servicio de Rensi.
   Al abrir, la grabación está guardada y se reproduce.
5. **«No mantener actividades»** (opciones de desarrollador) con el reproductor abierto y grabando: ir a INICIO y
   volver. La sonda mostró `motor=vivo`; la grabación sigue, sin hueco, y el reproductor se recompone sin abrir una
   segunda conexión con el proveedor.
6. **Audio en segundo plano durante la grabación:** con el audio de Rensi sonando detrás y grabando, parar la
   grabación: el audio sigue (`motor=vivo`, el servicio de audio sigue en `dumpsys`). Al revés: parar el audio y
   comprobar que la grabación sigue.
7. **Quitar de Recientes** grabando: el aviso desaparece y la sonda acaba en `motor=libre`. Al abrir no hay aviso
   ni grabación «en curso», y el archivo parcial está en Grabaciones y se reproduce hasta donde llegó.
8. `adb shell am force-stop <paquete>` grabando: sin aviso huérfano; al abrir, arranque normal. Denegar los avisos
   en Ajustes y repetir el paso 2: Rensi avisa de que no se verá «Grabando» y graba igual.

TV (Android 12, 32 bits):

9. Arranque en frío sin grabar: `dumpsys` no lista `RecordingService` y no aparece ninguna petición de permiso.
   Grabar, INICIO, otra app 10 min, volver: sigue sin hueco (`isForeground=true` mientras tanto).
10. Repetir en la TV los pasos 3 (con el aviso de Rensi al salir, que allí es la única señal), 4 parando desde
    dentro de Rensi, y 7. Por último, grabar y apagar la TV con el mando 5 min: anotar si sigue grabando (depende
    de cómo suspenda cada TV).
