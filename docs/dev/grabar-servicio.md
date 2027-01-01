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

## Qué garantiza

- Con Rensi detrás de otra app (INICIO en la TV, cambiar de app o apagar la pantalla en el teléfono), Android no
  congela ni mata el proceso por estar en segundo plano: el motor de Flutter y el aislado del relevo siguen
  corriendo, porque la actividad queda parada pero no destruida.
- Un bloqueo parcial del procesador (`PARTIAL_WAKE_LOCK`) solo mientras dura el servicio, con caducidad: sin él, un
  teléfono con la pantalla apagada duerme el procesador y el relevo dejaría de leer. No se retiene el wifi ni la
  pantalla.
- Aviso fijo «Grabando» con reloj (lo lleva el sistema) y acción «Parar», canal de avisos propio
  (`rensi_recording`, importancia baja). **Nunca** lleva el nombre del canal ni del programa: no hay forma de
  pasárselo.
- Sin restos: el servicio es `START_NOT_STICKY` y `stopWithTask`; si el proceso muere, Android quita el aviso y no
  lo vuelve a crear. Al nacer un motor de Flutter el plugin para el servicio y borra el aviso que pudiera quedar, y
  al soltarse el motor también. Si Dart pasa 3 min sin dar señales (el envoltorio late cada minuto), el servicio se
  para solo. Tope duro de 12 h: pide parar y se para.
- «Parar» llega a Dart como `stopRequested`; si Dart no llama a `stop()` en 15 s (o no hay motor), el servicio se
  para igual.

## Qué NO garantiza

- **Si la actividad se destruye, la grabación termina.** `MainActivity` no usa un motor en caché, así que al
  destruirse la actividad (quitar Rensi de Recientes, `finish()`, o que el sistema la destruya) Flutter destruye su
  motor y con él el aislado principal, que es quien lleva la grabación (`DvrService`). No se ha comprobado en un
  aparato si el aislado del relevo sobrevive unos instantes; da igual, porque sin el principal nadie lo gobierna.
  Por eso el servicio se para al soltarse el motor en vez de fingir que sigue. En ese caso `stopRequested` **no
  puede llegar**: no hay Dart que lo reciba. Para grabar sin actividad haría falta un motor de Flutter propio del
  servicio que lleve el relevo y `DvrService` («tramo B»), fuera de esta pieza.
- No sobrevive a «Forzar detención», a quedarse sin memoria con otra app pesada delante (un servicio en primer
  plano sube mucho la prioridad, no la hace absoluta) ni a ahorros de batería agresivos de algunos fabricantes.
- No se puede **arrancar** con Rensi ya detrás en Android 12+ (`ForegroundServiceStartNotAllowedException`,
  <https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start>): `start` devuelve
  `false`. Arrancado con Rensi delante, sigue al pasar detrás.
- Con los avisos denegados (Android 13+) el servicio **funciona igual** y la grabación sigue en segundo plano; lo
  que se pierde es el aviso en el panel y su «Parar» (queda en el gestor de tareas del sistema:
  <https://developer.android.com/develop/ui/views/notifications/notification-permission#exemptions>).
- En Android TV los avisos no se ven: el servicio protege igual, pero «Parar» solo existe dentro de Rensi.

## Cómo lo engancha Grabar

```dart
const keep = RecordingKeepAlive();                    // inyectable: DvrService(keep: falso) en pruebas
keep.stopRequested.listen((_) => pararGrabacion());   // difusión; vale antes del primer start
if (!await keep.askNotifications()) avisar(loc.rks_no_notice);   // al pulsar Grabar; en TV no pregunta
if (!await keep.start(count: 1)) avisar(loc.rks_not_kept);       // 0→1, con Rensi delante
await keep.update(count: 1, seconds: llevaSegundos);  // cada ~30 s; count 0 = stop
await keep.stop();                                    // al terminar; idempotente
```

`start` devuelve `true` fuera de Android (no hay nada que mantener). Los textos salen solos del idioma de Rensi.

## Guion de validación (sin ejecutar todavía)

Teléfono (Android 13+), build QA:

1. Instalación limpia. Abrir un canal y pulsar Grabar: aparece la petición de avisos; aceptar.
2. Bajar el panel: aviso «Grabando» con reloj, sin nombre de canal, con «Parar».
3. Ir a INICIO, abrir otra app 5 min y apagar la pantalla 5 min más. Volver: la grabación sigue y el archivo ha
   crecido todo ese tiempo (sin hueco).
4. Desde otra app, pulsar «Parar» en el aviso: el aviso desaparece en <15 s y la grabación queda guardada.
5. Grabar, quitar Rensi de Recientes: el aviso desaparece; al abrir Rensi no hay aviso ni grabación «en curso», y
   lo grabado hasta ahí está en Grabaciones.
6. Grabar y `adb shell am force-stop <paquete>`: sin aviso huérfano; al abrir, arranque normal.
7. Denegar los avisos (Ajustes del sistema) y grabar: Rensi avisa de que no se verá «Grabando»; repetir el paso 3
   y comprobar que graba igual.

TV (Android 12, 32 bits):

8. Arranque en frío sin grabar: ni aviso ni servicio (`adb shell dumpsys activity services <paquete>` no lista
   `RecordingService`), y no aparece ninguna petición de permiso.
9. Grabar, INICIO, abrir otra app 10 min, volver: la grabación sigue sin hueco; `dumpsys` mostraba el servicio
   con `isForeground=true` mientras tanto.
10. Parar desde Rensi: `dumpsys` ya no lista el servicio. Repetir grabando y apagando la TV con el mando 5 min:
    anotar si sigue grabando (depende de cómo suspenda cada TV).
