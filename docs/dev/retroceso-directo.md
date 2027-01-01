# Retroceso en directo y grabaciones

Código: `lib/playback/timeshift/`, `lib/services/dvr_service.dart`, `lib/screens/recordings_screen.dart`.
En `player_widget.dart` solo hay enganches (`LiveShiftHost`).

## Qué se eligió y por qué

**La caché de mpv, en disco, con un recortador propio.** Con el ajuste encendido (15, 30 o 60 min) el canal se abre
con `cache-on-disk=yes`, `demuxer-cache-dir=<caché de la app>/live_shift`, `demuxer-seekable-cache=yes` y
`cache-secs` igual a la ventana. Retroceder, adelantar y volver al directo son saltos dentro de esa caché: la
conexión con el proveedor es la misma de siempre y no se reabre.

Se descartó grabar segmentos por nuestra cuenta: haría falta una segunda conexión (muchos proveedores solo dan
una) o un proxy propio entre el proveedor y mpv, que dejaría fuera la reconexión del directo.

Medido en banco (mpv 0.40, TS 1080p a 6 Mb/s servido a ritmo real):

| | Caché en memoria (ajuste apagado) | Caché en disco |
|---|---|---|
| Arranque hasta la primera imagen | 0,79 s | 0,80 s |
| Escritura en disco | 0 | 45 MB/min (lo que pesa el canal) |
| Memoria del proceso | crece con lo guardado | estable; el índice son ~20 KB por segundo guardado |

Dos cosas de mpv obligan al recortador (`LiveShiftTrimmer`):

1. **Su archivo de caché solo crece.** Lo que mpv suelta no se reutiliza hasta cerrar el canal.
2. **Con la caché en disco, `demuxer-max-bytes` cuenta el índice en memoria, no el archivo.**

Como en un directo se escribe al ritmo del reloj, cada 5 s se apunta cuánto llevaba escrito el archivo. Todo lo
anterior a «ahora − ventana − 45 s» (o a lo que se está viendo, si va más atrás) se libera con
`fallocate(PUNCH_HOLE)`: el archivo conserva su tamaño aparente y el sistema de archivos recupera el espacio. La
interfaz nunca deja saltar a lo liberado.

## Espacio

- Nunca se toca el último GB libre (`kLiveShiftReserveBytes`). Si al abrir no caben 150 MB, el canal se ve sin
  retroceso y se avisa.
- Tope = lo libre menos ese GB, con techo de 190 MB por minuto de ventana. Si el tope es menor que la ventana, se
  guarda menos tiempo.
- Cada 15 s se vuelve a mirar lo libre: si otra cosa llenó la memoria, el tope baja; si no queda ni el mínimo, se
  devuelve la caché a memoria en el motor, DESPUÉS se reabre el canal (mpv decide dónde guarda al abrir) y se
  sigue vigilando hasta que no queda archivo.
- En pausa, al llenarse lo guardado se deja de recibir (no se reanuda sola). Al seguir se ve lo guardado y luego
  el directo.
- **Plan B**, si el almacenamiento no sabe liberar trozos: el archivo cuenta entero y, al llegar al tope, el canal
  se reabre en el directo con un archivo vacío y se avisa.
- Limpieza: cada sesión tiene su carpeta (`live_shift/s<pid>_<n>`). mpv borra su archivo al cerrar o cambiar de
  canal (`demuxer-cache-unlink-files=whendone`); la sesión borra su carpeta al cerrarse; al arrancar la app y al
  abrir un canal se barren las carpetas que no son de una sesión viva.

## Grabar

`DvrService.record`. Sin retroceso usa `stream-record` (lo que llega desde que se pulsa). Con retroceso usa
`dump-cache <lo más antiguo guardado> no <archivo>`: la grabación incluye lo ya visto. Cada 5 s se mira lo
libre en el destino (1 GB en la memoria del aparato, 200 MB en una unidad externa): por debajo, se para y se
guarda. Destino: la carpeta de la app o la de la app en una unidad USB o SD (`rec_location`).

**En Android hoy no graba.** El libmpv que trae `media_kit_libs_android_video` está compilado con
`--disable-muxers`: mpv no puede escribir ningún archivo (`dump-cache` contesta «Cache dumping stopped due to
error»). `DvrService.engineCanRecord` lo pregunta al motor (`av_guess_format("mpegts")`) y, si no hay muxer,
«Grabar», «Grabaciones» y «Carpeta de grabaciones» no se enseñan. Vuelven solas con un motor compilado con
`--enable-muxer=mpegts`; con el libmpv de escritorio la grabación está probada entera
(`test/integration/live_shift_real_test.dart`).

### Grabar en Android: el relevo local como motor

Sin esperar a un libmpv con muxers, graba el relevo local del directo (`LiveRelay.startRecording/stopRecording`):
copia a un archivo el mismo TS ya empalmado que le manda a mpv, en su aislado y sin frenar la imagen.
`DvrService` elige el motor en cada grabación (`DvrEngine`):

1. `cache` — el motor sabe escribir y el retroceso está encendido: `dump-cache` (incluye lo ya visto).
2. `relay` — el canal va por el relevo: graba el relevo, desde ahora (no guarda lo ya enviado).
3. `stream` — el motor sabe escribir: `stream-record`.

Si no hay ninguno (un canal HLS con el libmpv de Android, el relevo apagado, o un `.ts` que resultó ser una
lista y el relevo mandó directo), «Grabar» no se ofrece. Que el canal va por el relevo se sabe porque lo que
mpv tiene abierto es una dirección suya (`LiveRelay.original`), y el aviso `directo` lo desmiente.

- «Grabar» es una ficha del directo en TV (OK › Grabar): «Empezar»/«Parar». Grabando, la marca REC con la
  duración queda arriba aunque no haya controles.
- Para sola con aviso: `espacio`, `lento` (el destino no da abasto), `error` y `canal` (se cerró o se cambió).
  Zapear o salir la cierra y lo dice. El sitio lo vigilan los dos: el relevo (`df -Pk`) y `DvrService` cada 5 s
  con la medida de la app (`StatFs` en Android), que no depende de `df`.
- Margen libre: 1 GB en la memoria del aparato, 200 MB en una unidad externa.
- Destino: la memoria del aparato o la carpeta de la app en una unidad USB/SD, y solo si es una ruta de archivo
  normal en la que se puede escribir (`DvrService.usableFolder`); si no, no se ofrece.
- Archivo: `Canal-AAAAMMDD-HHMMSS.ts`, solo con letras, cifras, `_` y `-`.
- «Grabaciones» (Ajustes › Reproducción): ver con el reproductor de la app y borrar.
- Al cerrar el archivo se ordenan sus extremos (`lib/services/dvr/ts_head.dart`): el relevo empieza y acaba
  de copiar en cualquier paquete, así que el vídeo arrancaba a mitad de un grupo de imágenes y terminaba en un
  fotograma a medias (errores de decodificación al verlo). Se convierten en relleno los paquetes de vídeo
  anteriores a la primera imagen completa y los del último fotograma; el archivo no cambia de tamaño. Mejor
  aún sería que el relevo empezara a copiar en una imagen completa.
- `df -Pk` en Android (toybox): mismo formato que en Linux (`Filesystem 1024-blocks Used Available Capacity
  Mounted on`), la expresión del relevo lo lee. Comprobado en la consola del emulador; no desde dentro de la app.

Medido en el emulador (Google TV API 36, libmpv de media_kit sin muxers): ficha «Grabar», REC con duración,
dos cortes del proveedor durante la grabación, parar, lista con tamaño, salir grabando (aviso). El archivo
sacado del emulador: paquetes enteros, sin saltos de continuidad, 0 quejas del decodificador, duración = lo
grabado. Pendiente en TV real: VER una grabación con el decodificador por hardware. En el emulador, un TS
local (también uno normal, no grabado por la app) se queda sin imagen en `mediacodec_embed`, mientras que el
mismo archivo por HTTP y un MP4 local por la misma pantalla sí se ven; el modo por software del emulador no
llega a crear su contexto gráfico.

## Sin hacer

- **Grabar incluyendo lo ya visto en Android**: el relevo graba desde que se pide (`backlog` aún no hace nada).

- **Subida a Google Drive** (diseño): al terminar una grabación, subirla con el permiso `drive.file` que ya usa
  la copia de seguridad, a una carpeta «Rensi/Grabaciones» creada por la app. Subida reanudable de Drive
  (`uploadType=resumable`) en trozos de 8 MB, guardando la URL de sesión y el desplazamiento en una tabla para
  seguir tras un corte o un reinicio; solo con la app abierta; el archivo local se conserva hasta confirmar el
  tamaño remoto. Fila por grabación con su estado («Subiendo 40 %», «En Drive»).
- Grabación programada desde la guía y grabar con la pantalla apagada.
- Retroceso en el reproductor táctil (móvil): hoy solo tiene mando la interfaz de TV.
- Medir en la TV real la escritura y la liberación de espacio (f2fs).

## Convivencia con el colchón y el relevo local

- Las opciones de caché del directo las decide una sola función, `LiveBuffer.cacheOptions(seconds, rewind:)`. Con
  el retroceso encendido la sesión le pasa un `LiveRewindCache` (carpeta, ventana, tope del índice) y aplica lo que
  devuelve; al quedarse sin sitio vuelve a `cacheOptions(seconds)` con el tope de memoria del plano (96 MiB).
- El relevo local no cambia nada aquí: mpv abre `127.0.0.1` y guarda en disco lo que el relevo le entrega ya
  empalmado; un corte del proveedor no reabre el canal, así que lo guardado se conserva.
- El colchón de 30/60 s sigue ganando a 0,96×: con la caché en disco, `fw-bytes` y `demuxer-max-bytes` cuentan los
  dos solo el índice, así que no se da por lleno antes de tiempo.
- Sin sitio, la vigilancia mira al motor (`file-cache-bytes`), no a la carpeta: mientras mpv siga con un archivo de
  caché abierto, se insiste en reabrir, aunque el archivo ya esté borrado.
- El recorte va por la hora a la que se escribió cada trozo, y lo que se ve se escribió «colchón» segundos antes:
  el margen del recortador es 30 s + el colchón (el elegido o, si es mayor, lo que el motor lleve de verdad por
  delante). Con un margen fijo de 45 s y colchón de 60 s, el extremo de la ventana caía en lo ya liberado (medido
  con libmpv: el salto acababa ~15 s más adelante).
