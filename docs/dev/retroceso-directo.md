# Retroceso en directo y grabaciones

Código: `lib/playback/timeshift/`, `lib/services/dvr_service.dart`, `lib/screens/recordings_screen.dart`.
En `player_widget.dart` solo hay enganches (`LiveShiftHost`).

## Encendido de fábrica (15 min)

`live_shift_level` vale 1 si no hay nada guardado (`liveShiftDefaultLevel`). Quien ya tenía la app y nunca tocó el
ajuste no tiene la clave: pasa a encendido. Quien eligió «Apagado» tiene un 0 guardado y se respeta; ese 0 viaja en
su copia (por modelo de aparato). Una copia sin la clave no trae nada que aplicar: queda lo de fábrica, salvo que
este aparato ya tuviera un valor suyo, que no se toca. Tests: `test/repositories/live_shift_default_test.dart`.

**Solo en el reproductor de TV (con mando).** El táctil (móvil, tableta) aún no tiene controles para retroceder:
ahí «de fábrica» no guarda nada (`liveShiftMinutes(withRemote: false)`), para no escribir en el aparato sin que
sirva; si el usuario elige un valor a mano en Ajustes, se respeta como antes.

Como ahora lo tiene todo el mundo sin haberlo pedido:

- **Nunca más de una cuarta parte de lo libre** (`kLiveShiftFreeShare`), además del último GB que no se toca y del
  techo de 190 MB/min. Con 4 GB libres, 1 GB; con 1,3 GB libres, 300 MB (unos 7 min de un canal HD).
- **Si no cabe (menos de 1 GB + 150 MB libres), no se apaga: guarda en memoria.** La caché de fábrica del directo
  ya conserva 32 MiB de lo visto; se usa eso y nada más (`LiveShiftSession.memory`, tope de 90 s). No escribe en
  disco, no reabre el canal y no gasta más memoria que antes con el colchón de 15 s (con 30 o 60 s, que no
  guardaban nada de lo visto, 16 MiB). En ese modo la pausa es la de siempre (al seguir, vuelve al directo):
  `LiveShift.canPause` es falso y la ficha «Pausa» no sale.
- **Sin aviso en cada canal.** Que no cabe se dice una vez por sesión de la app (`LiveShiftHost._toldNoSpace`) y el
  motivo queda en el texto del ajuste (`liveShiftLimit`: poco espacio, o el almacenamiento no devuelve trozos), que
  se calcula también al arrancar (`LiveShiftSession.startUp`).
- **`fallocate(PUNCH_HOLE)` se prueba al abrir** con un archivo de 64 KB: si el almacenamiento no sabe, se guarda
  en memoria desde el principio en vez de reabrir el canal cada vez que se llena el tope. El plan B (reabrir) queda
  solo para cuando la liberación falla con el canal ya abierto.
- Si el sitio se acaba con el canal abierto: la caché vuelve a memoria, se reabre una vez y sigue en ese modo.

### Teclas

Con el retroceso encendido, en la TV en vivo:

| Tecla | Antes | Ahora |
|---|---|---|
| IZQUIERDA | lista de canales | retroceder en lo guardado |
| DERECHA | último canal | avanzar hasta el directo |
| ATRÁS (por detrás del directo) | salir del canal | volver al directo; la siguiente sale |
| ATRÁS (en directo) | salir | salir |

La lista sigue en **OK › Canales** y en la tecla **GUÍA**; el último canal pasa a una ficha nueva, **OK › Último
canal** (solo con el retroceso encendido), además de las teclas TV y «último canal» de los mandos que las tienen.
Una tecla con «Último canal» puesto a mano en «Mando» sigue yendo: las asignaciones del usuario las atiende
`remote_key_interceptor` antes de llegar aquí. No se ha ocupado otra tecla: en el directo no queda ninguna libre que tengan todos los mandos
(los colores, MENÚ, INFO y la estrella ya tienen oficio). Las teclas son del retroceso desde que el ajuste está
encendido, aunque aún no haya nada guardado (dicen «Aún no hay nada guardado»): no cambian de oficio según el
momento. Si el usuario puso otra acción en IZQUIERDA o DERECHA desde «Mando», manda la suya. La guía rápida del
mando dice «Retroceder / Avanzar». Las tres primeras veces que sale el banner, una línea dice dónde quedó la lista y
qué hace ATRÁS (`live_shift_keys`, con «Mostrar ayudas del mando»). Con el ajuste apagado, todo como antes.

### Peor caso: llenar el almacenamiento

| Camino | Qué pasa | Test |
|---|---|---|
| Varios cierres a la fuerza seguidos | cada arranque y cada canal abierto barren las carpetas que no son de una sesión viva ANTES de medir lo libre: como mucho quedan los restos de UN cierre (≤ el tope) hasta el siguiente arranque | `varios cierres a la fuerza seguidos…` |
| Arranque con restos que llenan el aparato | `startUp` barre y después mide; también con el ajuste apagado | `arranque con restos…` |
| Cambio de nivel con un canal abierto | el canal abierto sigue con su ventana y su tope hasta cerrarse (el ajuste se lee al crear el reproductor); uno nuevo mide lo libre ya descontado lo del otro | `cambio de nivel con un canal abierto…` |
| Otra app llena la memoria | cada 15 s se mira lo libre: baja el tope y, sin el mínimo, a memoria | `el aparato se queda sin sitio…` (+ libmpv real) |
| App cerrada a la fuerza y no se vuelve a abrir | los restos (≤ 25 % de lo libre, en la carpeta de caché de la app) se quedan; Android puede borrar esa carpeta si necesita sitio | — (límite conocido) |

### Coste y riesgos

Banco (`test/integration/live_shift_cost_bench_test.dart`, libmpv de escritorio, TS 1080p a ritmo de emisión, 6
rondas, mediana):

| | Apagado | Encendido (15 min) |
|---|---|---|
| Abrir el canal | 72 ms | 69 ms |
| Cambiar de canal | 127 ms | 133 ms |
| Escritura en disco a 6 Mb/s | 0 | 2,46 GB/h (42 MB/min) |
| Escritura en disco a 12 Mb/s | 0 | 4,95 GB/h (84 MB/min) |

En el banco el disco es rápido: la diferencia al abrir no se distingue del ruido. En la TV real (65", 32 bits, canal
1080 real, medido por el validador): ~41 MB/min, plano desde el minuto 16 (645 MB), ~2,5 GB/h, 643 MB de restos
tras `am force-stop` que el barrido libera al abrir.

**Riesgo: desgaste de la memoria flash.** Con el retroceso encendido se escribe TODO lo que se ve: ~2,5 GB por hora
de TV (6 Mb/s); el doble en un canal de 12 Mb/s. Cuatro horas al día son ~10 GB/día, ~3,6 TB al año. La eMMC de una
TV (8–16 GB, sin dato público de aguante) suele aguantar del orden de unos miles de ciclos de borrado: en una de
8 GB, ~3,6 TB al año son ~450 reescrituras completas al año, más la amplificación de escritura del propio
almacenamiento (mayor cuanto más lleno está). Es el coste de fondo de tenerlo encendido para todos, y no se ve en
ninguna prueba corta. Lo que lo acota hoy: el 25 % de lo libre no reduce lo ESCRITO (solo lo ocupado). Si preocupa:
bajar el valor de fábrica a «en memoria» en aparatos con poca memoria interna, o escribir solo tras la primera
pausa o retroceso.

**Otro riesgo: tirones.** `LiveBuffer` anota que en la memoria interna de una TV la caché en disco daba tirones
(por eso el directo de fábrica la tenía en memoria). En la TV medida no se han visto con 15 min; falta medir
abrir/zapear con poco sitio, 30/60 min y aparatos más lentos.

Para probar poco sitio en una TV o emulador (solo app de pruebas): `qa_pref qa_free_mb=900`.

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

- Nunca se toca el último GB libre (`kLiveShiftReserveBytes`). Si al abrir no caben 150 MB, se guarda en memoria
  (ver «Encendido de fábrica»).
- Tope = lo libre menos ese GB, nunca más de un cuarto de lo libre, con techo de 190 MB por minuto de ventana. Si el tope es menor que la ventana, se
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
- «Grabaciones» (Ajustes › Reproducción): cada fila con fecha, hora, duración y tamaño; arriba, lo que ocupa
  todo lo grabado y lo libre en la carpeta donde se graba. OK: ver o borrar (borrar pide confirmación).
- La duración sale del propio archivo (`lib/services/dvr/ts_info.dart`): la diferencia entre el primer reloj
  (PCR) y el último, leyendo 1 MiB de cada extremo. No hay índice aparte que pueda quedarse desfasado: la
  lista es lo que hay en la carpeta.
- **Ver** una grabación: el reproductor normal de la app, con el archivo servido por `127.0.0.1`
  (`lib/services/dvr/recording_server.dart`, con saltos por `Range`, una ruta con clave al azar y solo mientras
  se ve). Es el camino que tiene medido el decodificador por hardware (una película por HTTP); un TS abierto
  como archivo local se quedó sin imagen en el emulador.
- **Duración máxima** (Ajustes › Reproducción › «Duración máxima al grabar»: 1, 2, 3 —de fábrica— o 4 h, o sin
  límite): al llegar, la grabación se para sola, queda guardada y se dice. Es para la que se queda olvidada; el
  límite por espacio sigue aparte.
- **Cierre a la fuerza** (se va la luz, el sistema mata la app): mientras se graba hay una marca
  `<archivo>.ts.grabando` al lado. Al arrancar la app y al abrir «Grabaciones», `DvrService.recover()` cierra
  bien cada archivo con marca: lo recorta a paquetes enteros, ordena sus extremos como al parar y quita la
  marca; si no llegó a tener nada, lo borra. Un TS no necesita cabecera final: lo escrito hasta el corte vale.
- **Pausar mientras se graba** (ficha «Pausa», o INICIO, que en la TV pausa el reproductor): el reproductor
  deja de leer del relevo y, como el relevo entrega y copia en el mismo paso (`_send` espera al `flush` del
  oyente), dejaría de copiar sin avisar. Hasta que el relevo separe la grabación de la entrega (su R1), la
  app cierra la grabación al pausar (`_stopRecordingForPause`): guardada, con aviso y motivo `paused` en la
  ficha. Nunca queda un REC contando en falso.
- «Grabaciones» se abre desde TV en vivo › Opciones (`LiveGroupAction.recordings`) y desde Ajustes ›
  Reproducción. En el reproductor táctil el botón de grabar sale apagado, con su motivo al tocarlo, cuando el
  canal no se puede grabar; la marca REC dice al lector de pantalla «Grabando, N minutos»
  (`TvRecordingMark.spoken`). Al empezar se dice cuánto cabe (`DvrService.fits()`: lo libre menos el margen a
  45 MB/min, sin pasar de la duración máxima).
- **Ficha por grabación** (`lib/services/dvr/recording_card.dart`, `<archivo>.ts.json`): canal como se veía,
  programa de la guía al empezar, por qué terminó (`RecordingEnd`), por dónde se dejó de ver, si está vista y
  el nombre puesto a mano. Nunca la dirección del canal. Sin ficha la grabación sigue valiendo. El progreso
  de «continuar» vive aquí y no en el historial (se lee del historial al salir del reproductor y se borra).
- **FAT32**: la escritura falla al llegar a 4 GB − 1; se reconoce por el tamaño y el motivo es `fileLimit`
  («tamaño máximo de archivo de la unidad»), no «fallo al escribir». El troceo en partes es el tramo C.
- **Zapear o salir mientras se graba**: la grabación se cierra, queda guardada y se dice («Grabación guardada:
  se cerró al cambiar de canal o salir»). Seguir grabando un canal mientras se ve otro costaría una segunda
  conexión del proveedor; y seguir grabando fuera del reproductor exigiría mantener vivo el relevo sin nadie
  mirando (no lo hace hoy). Se prefirió parar y decirlo.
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

- **La grabación debe SEGUIR al pausar, cambiar de canal o salir** (alcance de producción). Hoy se cierra
  (guardada, con aviso y motivo): es el estado honesto mientras el relevo copie al entregar. Con el relevo R1
  (`LiveRelay.startRecording(..., keepAlive: true)`) `DvrService.survivesPause` pasa a ser cierto para el
  motor `relay` y `_stopRecordingForPause` deja de actuar; el aviso y el motivo `paused` quedan solo para
  cuando no hay relevo R1. Lo mismo para zapear y salir (tramo B).

- **Grabar incluyendo lo ya visto en Android** («grabar desde hace N min»): no es viable hoy. Lo ya visto lo
  guarda mpv en su caché del retroceso, en un formato propio que solo él sabe volcar (`dump-cache`), y el libmpv
  de Android no tiene muxers; el relevo no guarda lo ya enviado (`backlog` aún no hace nada). Harían falta o un
  libmpv con `--enable-muxer=mpegts`, o que el relevo guardase en disco los últimos minutos del TS (duplicando
  lo que ya escribe el retroceso). Con el libmpv de escritorio sí se incluye (motor `cache`).
- **Seguir grabando al salir del reproductor** (misma conexión, sin imagen): pide al relevo mantener la sesión
  sin cliente.

- **Subida a Google Drive** (diseño): al terminar una grabación, subirla con el permiso `drive.file` que ya usa
  la copia de seguridad, a una carpeta «Rensi/Grabaciones» creada por la app. Subida reanudable de Drive
  (`uploadType=resumable`) en trozos de 8 MB, guardando la URL de sesión y el desplazamiento en una tabla para
  seguir tras un corte o un reinicio; solo con la app abierta; el archivo local se conserva hasta confirmar el
  tamaño remoto. Fila por grabación con su estado («Subiendo 40 %», «En Drive»).
- Grabación programada desde la guía y grabar con la pantalla apagada.
- Retroceso en el reproductor táctil (móvil): hoy solo tiene mando la interfaz de TV.
- Medir en la TV real la escritura y la liberación de espacio (f2fs).

## Tramo B (grabar sin reproductor): lista de lo que la app tiene que cerrar

Al pasar a la firma R1 del relevo (`keepAlive`), además de lo evidente (`DvrService` sin `Player`, REC global,
pregunta al cambiar de canal), estos son los caminos por los que la app abriría una SEGUNDA conexión al
proveedor mientras se graba, cada uno con su test:

- `PlayerLinks.httpStatus` (pregunta directa al proveedor cuando un canal falla; la llaman `_diagnose`,
  `_liveFailedOnce`, `_onWaitError`, `_askFailure`, `_giveUp`): la guarda va DENTRO de `httpStatus`, un solo
  sitio: si el relevo graba ese canal (`LiveRelay.isRecording(url)`, y también mientras un
  `startRecording(open: true)` está pendiente) no se pregunta y se contesta «temporal».
- La cura de extensión (`swapUrlExtension`) cambia `contentItem.url`; el relevo casa el canal por cadena
  exacta: grabando no se cambia la dirección (o se compara por `LiveRelay.channelKey`).
- «Enviar a la tele» (`_recastToTv`): el receptor abre su propia conexión con la misma cuenta. Grabando se
  avisa («Se está grabando aquí: la otra TV usará otra conexión») o se impide si se llega al límite.
- `directo` se compara por `data['canal'] == LiveRelay.channelKey(url)` (cierra el aviso tardío de otro canal).
- `DvrService.survivesPause` pasa a cierto para el motor `relay`: pausar e INICIO dejan de cerrar la grabación.
- FAT32: `rotateRecording(url, nextPath)` antes de 4 GB (evento `grabación parte`), tramo C.

## Cambios que harían falta en el relevo (propuesta, sin hacer)

Hoy (`lib/playback/live_relay/live_relay.dart`) un canal del relevo (`_Channel`) vive lo que vive la conexión
del reproductor: `_send` escribe al socket `_down` y copia a la grabación (`_record`); cuando el reproductor
cierra o cambia de canal, `_leave()` corta al proveedor y cierra la grabación con `motivo: canal`. La grabación
es un apéndice de la entrega. Las dos funciones que faltan piden darle la vuelta: que el canal pueda existir
sin reproductor, y que guarde lo que ya entregó.

### 1. Seguir grabando sin reproductor (salir al menú, apagar la pantalla, zapear)

Cambio en el relevo:

- `_Channel` deja de depender de `_down`: pasa a tener cero o un «oyente». `_send` escribe al oyente si lo hay
  y siempre a la grabación. `_leave()` se parte en dos: `_detach()` (se fue el reproductor) y `_end()` (se
  acaba el canal). Con una grabación en marcha, `_detach()` no corta al proveedor: la bomba (`_pump`), el
  empalme (`TsSplicer`), el vigilante de silencio y los reintentos siguen igual, pero **sin latido** (no hay a
  quién mandarlo) y con los reintentos sin tope de paciencia del reproductor (hoy `_retries = [0, 1, 2]` y se
  rinde; grabando sola debe insistir con espera creciente hasta N minutos y, si no vuelve, cerrar con un motivo
  nuevo `proveedor`).
- Volver a engancharse: si el reproductor pide el mismo canal (`urlFor(url)`) mientras se graba solo, el relevo
  **no abre otra conexión**: engancha el oyente al canal vivo (empieza a entregarle en el siguiente PAT/PMT +
  imagen completa). Es lo que hace que «volver al canal que se graba» cueste cero conexiones.
- API nueva hacia la app (todo por el puerto de órdenes que ya existe, `_ask`):
  - `LiveRelay.startRecording(url, path, {reserveBytes, keepAlive: true})` — `keepAlive`: la grabación no
    muere con el reproductor.
  - `LiveRelay.recording` → `({String url, String path, int bytes, int ms})?` para que la app sepa al arrancar
    una pantalla si hay una grabación sola en marcha (hoy el estado vive en `DvrService` y basta, pero el
    relevo es quien sabe si sigue viva).
  - Evento `grabación fin` con motivos nuevos: `proveedor` (no volvió) además de los de hoy; `canal` deja de
    salir cuando `keepAlive`.
  - `closeAll()`/`closeOwner()` no deben cerrar un canal con `keepAlive` (hoy los llama el reproductor al
    cerrarse); `stop()` sí.
- Zapear a OTRO canal mientras se graba: con lo anterior el relevo ya lo permite, pero son **dos conexiones
  del proveedor a la vez**. El relevo no puede saber cuántas admite la cuenta: lo decide la app (Xtream da
  `max_connections` y `active_cons` en `player_api.php`; en M3U no se sabe). La respuesta 403/«demasiadas
  conexiones» al abrir el segundo canal tiene que llegar a la app distinguida de un fallo normal (hoy es un
  `fin {motivo: estado}`), para poder decir «para ver otro canal hay que parar la grabación».

Cambio en la app (mío): `DvrService` deja de atar la grabación a un `Player` (hoy `stop(player)` y el vigilante
de espacio lo llevan); indicador REC fuera del reproductor (inicio, lista de canales) con «Parar»; al abrir
otro canal grabando, preguntar según las conexiones de la cuenta; la duración máxima y el espacio ya se vigilan
sin reproductor. Android: un servicio en primer plano con notificación mientras se graba, o el sistema mata el
proceso con la app en segundo plano (en TV, al pulsar INICIO). Sin ese servicio esto no es fiable.

Horas: relevo 10–14 h (partir `_leave`, oyente opcional, reenganche en imagen completa, reintentos largos,
tests con proveedor que corta y con reenganche); app 12–16 h (DvrService sin reproductor, REC global, diálogo
de conexiones, servicio en primer plano Android + permisos, 10 idiomas, tests de widget y e2e); verificación en
TV real 3–4 h. **Total 25–34 h.**

### 2. Guardar lo ya enviado («grabar desde hace N min»)

Lo ya visto hoy solo lo tiene mpv en su caché del retroceso (formato propio; el libmpv de Android no puede
volcarlo). Dos caminos:

- **A. Anillo en el relevo** (recomendado). El relevo guarda en disco los últimos N minutos del TS que entrega,
  en trozos de tamaño fijo (p. ej. 8 MiB) en `cache/live_relay_ring/<sesión>/NNNNNN.ts`, borrando los más
  viejos; cada trozo empieza en PAT+PMT y apunta el desplazamiento de su primera imagen completa y el reloj
  (PCR) de inicio. API:
  - `LiveRelay.keepBack(Duration window, {required int maxBytes, required int reserveBytes})` — lo fija la app
    al abrir el canal (0 = apagado, como hoy).
  - `LiveRelay.kept(url)` → `Duration` guardada (para ofrecer «desde hace 5 / 10 / 15 min»).
  - `startRecording(url, path, {backlog})` — el parámetro `backlog` que ya existe empieza a valer: el archivo
    arranca con los trozos del anillo desde la imagen completa más cercana a `ahora − backlog` (copia en el
    aislado, sin frenar la entrega) y sigue con lo nuevo sin costura (mismo flujo ya empalmado).
  - Evento `anillo {motivo: espacio|lento}` si se apaga solo.
  Coste: **escritura doble** mientras el retroceso de mpv también guarde a disco (~2,5 GB/h cada uno, medido
  en la TV). Para no duplicar, el paso siguiente natural es que el retroceso lea del anillo (mpv abre el
  relevo con `Range`/posición y el relevo sirve del disco): eso reemplaza `LiveShiftSession` en disco y es otro
  proyecto (30+ h, toca el retroceso recién estabilizado). Intermedio razonable: anillo solo cuando el
  retroceso está encendido, con el mismo presupuesto repartido (p. ej. retroceso 15 min + anillo 15 min dentro
  del tope actual de espacio), y apagado en el modo «en memoria».
- **B. libmpv con muxer** (`--enable-muxer=mpegts` en la compilación de `media_kit_libs_android_video`): el
  motor `cache` (`dump-cache`) que ya funciona en escritorio valdría en Android sin tocar el relevo. Exige
  mantener una compilación propia de libmpv para 4 ABIs (hoy viene del paquete): 8–12 h la primera vez más el
  mantenimiento en cada subida de media_kit, y riesgo en el decodificador por hardware recién afinado. No
  recomendado salvo que ya se vaya a compilar libmpv por otro motivo.

Horas del camino A: relevo 12–16 h (anillo con poda, índice de imágenes completas, copia al grabar, espacio,
limpieza de restos al arrancar, tests); app 6–8 h (presupuesto de espacio compartido con el retroceso,
elegir «desde ahora / hace 5 / 10 / 15 min» en la ficha, 10 idiomas, tests); medir escritura y desgaste en TV
real 3 h. **Total 21–27 h.**

### Orden

Las dos comparten la pieza «el canal no depende del reproductor / el relevo escribe a disco»: hechas juntas,
unas 40–50 h en total en vez de 46–61. Primero (1): es lo que más se nota (hoy salir corta la grabación).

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
