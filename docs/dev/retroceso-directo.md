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

- **Subida a Google Drive** (diseño): al terminar una grabación, subirla con el permiso `drive.file` que ya usa
  la copia de seguridad, a una carpeta «Rensi/Grabaciones» creada por la app. Subida reanudable de Drive
  (`uploadType=resumable`) en trozos de 8 MB, guardando la URL de sesión y el desplazamiento en una tabla para
  seguir tras un corte o un reinicio; solo con la app abierta; el archivo local se conserva hasta confirmar el
  tamaño remoto. Fila por grabación con su estado («Subiendo 40 %», «En Drive»).
- Grabación programada desde la guía y grabar con la pantalla apagada.
- Retroceso en el reproductor táctil (móvil): hoy solo tiene mando la interfaz de TV.
- Medir en la TV real la escritura y la liberación de espacio (f2fs).

## Tramo B (grabar sin reproductor): cómo queda

Con el relevo R1 (`startRecording(..., keepAlive: true)`) la grabación es una sesión del relevo con 0 o 1
oyente; `DvrService` la lleva sin `Player`:

- **Pausa, INICIO, salir del reproductor**: no la cierran (`DvrService.survivesPause`, `outlivesPlayer`). Al
  cerrarse el reproductor llama a `DvrService.detach` y avisa «Sigue grabando {canal}…».
- **Quién la enseña**: `DvrService.presenter` es el reproductor del canal que se graba (su marca y su ficha
  «Parar»). Sin él, la enseña `RecordingBridge` (`lib/widgets/recording/recording_bridge.dart`), puesto en el
  `builder` de la app: marca «REC mm:ss» sobre cualquier pantalla, y el aviso si se para sola
  (`onStoppedApart`). En TV la marca no se enfoca; se para desde «Grabaciones» (fila «Grabando ahora», OK,
  OK) o desde la ficha «Grabar» de cualquier canal (pregunta «¿Parar la grabación de {canal}?»).
- **Segunda conexión: nunca sin preguntar.** `_mayOpenWhileRecording` (al entrar al reproductor y al zapear)
  y `_mayCastWhileRecording` (enviar a la tele) enseñan `askRecordingSwitch`: «Parar y cambiar» (foco) ·
  «Seguir grabando (usa 2 de tus N conexiones)» · «Quedarme aquí» (= ATRÁS). «Seguir» solo se ofrece si
  `RecordingSwitchPlan.canKeep`: tope conocido (`LiveConnections.max`, solo Xtream) y grabar + ver +
  descargas en curso caben. No se recuerda la respuesta. Abrir el MISMO canal que se graba no pregunta: el
  relevo lo engancha sin conexión nueva (se casa por `PlayerLinks.recallKey`, lista + id, no por dirección).
  Lo local (descargas, «Ver» una grabación: lista `__offline__`) no cuenta.
- **Vista previa de la guía**: `LiveConnections.mayPreview` es falso mientras se graba, e `inUse()` cuenta la
  grabación que va por detrás.
- **Pregunta de diagnóstico** (`PlayerLinks.httpStatus`): si el relevo graba ese canal
  (`LiveRelay.isRecording(url)`) no se hace y se contesta null («temporal»): 0 conexiones de más.
- **«Guardando…»**: `stopRecording` puede tardar hasta 60 s; `DvrService.saving` es cierto hasta que
  `LiveRelay.isRecording(url)` es falso. Mientras, `record()` devuelve `DvrProblem.saving` y un 0 del relevo
  no se toma por «nada que guardar» (se mira el archivo al soltar).
- **Proveedor**: `grabación espera`/`vuelve` → `DvrService.retrying`; `fin {motivo: proveedor}` →
  `DvrProblem.provider`, ficha `RecordingEnd.provider`.
- `directo` se compara por `data['canal'] == LiveRelay.channelKey(url)`.

- **Carrera al empezar**: mientras `_toggleRecording` arranca (guía + relevo) el zapeo se rechaza con aviso
  (`_dvrBusy`); tras `record()` se llama a `_syncRecording()` y la ficha lleva el canal para el que se pidió.
- **Tras «Seguir grabando»** zapear a un tercer canal no vuelve a preguntar (sustituye la conexión de ver); sí
  si el hueco cambia (`_keptPlan` frente al plan de ahora).
- **«Guardando…» cuenta**: `DvrService.holdsConnection` (grabación por detrás, o cerrándose) lo miran
  `LiveConnections.inUse`/`mayPreview`, las descargas (`recordingApart`) y el reproductor, que no abre otro
  canal hasta que el relevo suelta.

### Compuerta (`RecordingGate`)

Apagada de fábrica. La enciende, en ejecución, la preferencia de aparato `qa_grabar=1`, que solo escribe la app
de pruebas (`--es qa_pref qa_grabar=1`; docs/QA.md). Apagada: `DvrService.canRecord`/`offered` son falsos (sin
ficha ni botón, sin los tres ajustes, sin «Grabaciones» en el menú), `record()` devuelve fallo sin tocar relevo ni
disco, `recordingLayers()` no pone nada sobre la app (ni marca ni servicio de Android) y la fila de fichas del
reproductor de TV es la de antes, sin tocar. En las pruebas automáticas viene encendida salvo en las que
comprueban que apagada no deja rastro.

### Partes (FAT32)

En una carpeta externa se pide al relevo `maxPartBytes` = 3900 MiB (`DvrService.partBytes`): la grabación sigue
en `a.part002.ts`, `a.part003.ts`… sin cortar la conexión. `Recording.partsOf`/`firstOf` las reconocen: en la
lista es UNA fila (tamaño y duración sumados), se borra entera, `recover()` recorta la última parte a paquetes
enteros y quita la vacía, y `RecordingServer.serveAll` las sirve seguidas como un solo vídeo (con `Range` que cruza
de una a otra). La ficha y la marca van solo junto a la primera. Un hueco en la numeración corta la cadena.

### Grabaciones protegidas

Si el canal es de una categoría oculta o con PIN, tiene candado, es contenido para adultos (`adult_content.dart`)
o se graba en incógnito (se pregunta antes: «Esta grabación quedará guardada»), la grabación hereda la protección
(`RecordingCard.locked`): el archivo se llama `Grabacion-fecha.ts` y la ficha que va junto al vídeo no lleva ni
canal ni programa ni título; esos nombres se guardan en `<carpeta de la app>/recordings/.fichas/`
(`RecordingCard.privateDir`), nunca en la unidad externa. En «Grabaciones» sale como «Grabación protegida» hasta
que la sesión parental está abierta, y «Ver» pide el PIN. Mientras se graba, la marca y las preguntas dicen «un
canal protegido». Límite conocido: se abre con nombre neutro y su progreso se mueve a la ficha al volver; si la
app muere viéndola queda, hasta reabrir «Grabaciones», una fila de historial de la lista «sin conexión» con ese
nombre neutro.
El registro (`LiveEvents`) nunca lleva rutas: de los avisos del relevo se quitan `url`, `path` y `siguiente`.

Salir del reproductor mientras la grabación ARRANCA (aún sin respuesta del relevo): al irse se cierra el canal y la
grabación no llega a empezar; se dice sobre la pantalla que quede, con su motivo («No se pudo grabar este canal», «No
hay espacio para grabar.»), salvo que ya haya otro reproductor abierto (sería «este canal» de otro); no queda archivo,
ficha ni conexión (`player_live_record_leave_start{,_space,_other}_e2e_test`).

«Parar la grabación y salir» (`ConfirmExitScope`): «Guardando…» a pantalla completa hasta que `stop()` termina. La
capa se queda con el foco y se traga OK, cruceta y toques; ATRÁS no hace nada mientras guarda (no vuelve a abrir la
pregunta) y se sale UNA vez. Tope propio (`savingPatience`, 100 s): si no se cierra a tiempo NO se sale, la capa se
quita, el mando vuelve a donde estaba y se dice («La grabación tarda en cerrarse y no se ha salido…»).

### Grabar desde hace N min (lo ya visto)

Ajuste `rec_back_minutes` (0/5/15/30; **0 de fábrica**; en la copia solo vuelve al mismo modelo de aparato; solo se enseña donde graba el relevo).
`DvrService.applyKeepBack()` (al arrancar, al cambiar el ajuste y al encender `qa_grabar`) llama a
`LiveRelay.keepBack(ventana, directory: <caché de la app>/visto, maxBytes: minutos × 45 MiB × 3, reserveBytes: 1 GB)`;
apagado o con la compuerta apagada no se llama nunca y el directo no escribe nada. Vale para los canales que se
abran después. Al pulsar «Grabar», si `LiveRelay.kept(url)` ≥ 1 min se pregunta «Grabar desde ahora» / «Grabar
desde hace N min» (N = lo guardado de ESE canal); lo elegido va en `record(backlog:)` → `startRecording(backlog:)`.
La hora de inicio (marca REC, fila) cuenta desde lo ya visto, y el sitio libre exigido también.

Avisos en pantalla: `anillo` (el relevo dejó de guardar: poco sitio, disco lento, error) → aviso en el reproductor
(«Lo ya visto ha dejado de guardarse…»); `grabación aviso` con `salto` (falta un trozo en medio) o
`copia_incompleta` (no dio tiempo a copiarlo todo antes de cerrar) → aviso una vez (`RecordingBridge`, haya o no
reproductor) y marca en la ficha (`RecordingCard.gap`/`partial`): la fila dice «Le falta un trozo de lo ya visto».

Límites: lo ya visto de un canal protegido también pasa por esa caché (carpeta privada de la app, el relevo la
vacía al empezar y al cerrar el canal); es una segunda escritura además de la del retroceso (no medida en TV).

Pendiente de este tramo: el servicio en primer plano de Android (`RecordingKeepAlive`, otra rama) para que el
sistema no mate la app con la pantalla apagada (enganchado en `RecordingBridge`; sin probar en aparato); las descargas que EMPIEZAN mientras se graba no preguntan (sí cuentan para ofrecer
o no «Seguir grabando»).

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
- El directo va siempre a 1,00×: el ajuste «Búfer» (30/60 s) es el tope de lo que se guarda por delante, no un
  objetivo que se persiga. Con la caché en disco, `fw-bytes` y `demuxer-max-bytes` cuentan los dos solo el índice.
- Sin sitio, la vigilancia mira al motor (`file-cache-bytes`), no a la carpeta: mientras mpv siga con un archivo de
  caché abierto, se insiste en reabrir, aunque el archivo ya esté borrado.
- El recorte va por la hora a la que se escribió cada trozo, y lo que se ve se escribió «colchón» segundos antes:
  el margen del recortador es 30 s + el colchón (el elegido o, si es mayor, lo que el motor lleve de verdad por
  delante). Con un margen fijo de 45 s y colchón de 60 s, el extremo de la ventana caía en lo ya liberado (medido
  con libmpv: el salto acababa ~15 s más adelante).

## Relevo R1: grabar sin reproductor — firma congelada

Lo que la app puede dar por fijo del relevo (`lib/playback/live_relay/live_relay.dart`) para «seguir grabando
al salir del reproductor». El comportamiento del directo sin grabar no cambia.

```dart
/// false si no hay nada que grabar: el canal no está abierto en el relevo (y
/// `open` es false), el proveedor no da vídeo (con `open`), no se pudo crear
/// el archivo, o YA hay otra grabación (una a la vez).
static Future<bool> startRecording(String url, String path,
    {required int reserveBytes,
    Duration backlog = Duration.zero, // empezar por lo ya visto (con keepBack)
    bool keepAlive = false, // true: no muere con el reproductor
    bool open = false, // true: si el canal no está abierto, lo abre el relevo
    Duration giveUpAfter = const Duration(minutes: 10), // sola y sin proveedor
    int maxPartBytes = 0, // tope de cada archivo (0: sin tope); parte solo
    @visibleForTesting int? freeBytes});

/// Cierra el archivo y devuelve los bytes. Sin reproductor enganchado, cierra
/// también la conexión con el proveedor. Con la grabación aún arrancando, la
/// cancela (y aquel `startRecording` devuelve false).
static Future<int> stopRecording(String url);

/// Sigue grabando en `nextPath` sin cerrar la conexión ni perder nada: el
/// cambio cae en la siguiente imagen completa y el archivo nuevo empieza por
/// las tablas. false si ese canal no se graba. Cuando se ha hecho: `grabación
/// parte`.
static Future<bool> rotateRecording(String url, String nextPath);

/// Guarda en disco lo último entregado de cada canal que se abra desde ahora
/// (Duration.zero: apagado, de fábrica). `directory`: una carpeta de caché
/// solo para esto; el relevo borra de ahí los restos de otras ejecuciones.
static void keepBack(Duration window,
    {required String directory, required int maxBytes, required int reserveBytes});

/// Cuánto hay guardado de ese canal ahora mismo.
static Future<Duration> kept(String url);

/// Identificador del canal que se puede apuntar: su número de orden en esta
/// ejecución (`c1`, `c2`…). No se saca de la dirección ni vale en otra.
static String channelKey(String url);

/// El relevo graba ese canal (sin preguntar al aislado): tiene su conexión
/// abierta y nadie más debe abrir otra con el proveedor.
static bool isRecording(String url);

/// Lo que el relevo graba ahora mismo (se lo pregunta a su aislado), o null.
static Future<LiveRecording?> recording();

typedef LiveRecording = ({
  String url,
  String path,
  int bytes,
  int ms,
  bool keepAlive,
  bool listening, // hay un reproductor enganchado
  bool retrying, // sin proveedor, reintentando
});

/// Avisos de la grabación. Aparte de `onEvent`, que es del reproductor y se
/// pisa en cada apertura: este lo oye quien lleve la grabación, sin reproductor.
static void Function(String event, Map<String, Object> data)? onRecording;
```

- **`keepAlive`.** El canal pasa a tener cero o un oyente. Al irse el reproductor (cierre, `closeAll()`,
  `closeOwner()`, zapeo, pausa larga) el canal NO se cierra: sigue con su única conexión, grabando solo.
  `closeAll()` y `closeOwner(owner)` solo sueltan al oyente de un canal con grabación `keepAlive` viva; lo
  cierran `stopRecording(url)` y el fin de la grabación.
- **Volver al mismo canal.** Pedir `urlFor(url)` del canal que se graba engancha al reproductor al canal vivo:
  ninguna conexión nueva con el proveedor. Empieza por PAT/PMT y la siguiente imagen completa. Si quien vuelve
  es otro reproductor (otro `owner`), el canal pasa a ser suyo: `onFields` y `closeOwner` van con el `owner`
  nuevo.
- **Ver OTRO canal mientras se graba.** Funciona con normalidad: dos canales vivos, cada uno con su única
  conexión (son dos conexiones de la cuenta; lo decide la app). Nunca dos conexiones por el mismo canal.
  Si ese otro canal falla, su `fin` lleva `grabando: 1`: solo informa de que había una grabación viva, para
  poder decir «para ver otro canal hay que parar la grabación».
- **`open`.** Para una grabación programada, que arranca sin reproductor: el relevo abre él la conexión, con
  el mismo agente que el reproductor (`LiveRelay.agent`), y el canal nace solo (`keepAlive` implícito).
- **Sin proveedor.** Grabando sola insiste con espera creciente (1, 2, 4, 8, 15, 30 s y cada 30 s) hasta
  `giveUpAfter` seguidos sin datos; no hay más tope que ese (lo fija la app). Si no vuelve, cierra con
  `proveedor`. Un 401/403/404 cierra ya, con `proveedor` y `estado`. Con reproductor enganchado, donde hoy el
  relevo se rendiría solo se suelta al oyente: sus reaperturas se reenganchan sin gastar conexiones.
- **El reproductor no frena la grabación.** Grabando (con o sin `keepAlive`), lo que va al reproductor espera
  en una cola acotada (16 MiB) y el relevo sigue leyendo del proveedor; si el reproductor no lee (pausa larga)
  se le suelta (`grabación sola`, `motivo: pausa`) y la grabación sigue: al reanudar reabre el canal y se
  engancha sin conexión nueva. Sin `keepAlive`, la grabación sigue muriendo cuando el reproductor CIERRA o
  cambia de canal. Sin grabar, el camino de hoy.
- **Archivo.** Empieza siempre en una imagen completa, con PAT y PMT por delante (si el flujo no las marca,
  a los 2 s en el primer inicio de imagen). Si `startRecording` falla después de crear el archivo, lo borra:
  no queda uno de 0 bytes.
- **Un `false` o un `stopRecording` son firmes.** Si `startRecording` devuelve false (también porque la
  respuesta no llegó a tiempo: 10 s, 30 s con `open`) o se llama a `stopRecording` mientras arranca, no queda
  grabación, ni conexión abierta por ella, ni archivo.
- **Lo ya visto (anillo).** Con `keepBack` el relevo guarda lo entregado en trozos (unos 4 MiB o 10 s) que
  empiezan en una imagen completa con PAT y PMT; borra lo que sale de la ventana o pasa de `maxBytes`. Con
  `backlog`, `startRecording` llena el archivo COPIANDO del anillo desde el trozo que empieza justo antes de
  «ahora − backlog» (precisión: un trozo; si hay menos guardado, desde lo más antiguo) hasta alcanzar lo que se
  está entregando, y desde ese punto exacto sigue con lo nuevo: un solo TS seguido. Mientras copia, lo nuevo
  espera en el anillo (en disco), no en memoria. Mientras se graba NO se guarda aparte (no se escribe dos
  veces): al acabar la grabación el anillo empieza de cero. Se apaga solo, con `anillo` (`motivo`: `espacio`,
  `lento`, `error`), y el canal sigue igual. Al cerrarse el canal se borra lo suyo. Sin `keepBack`, nada de
  esto existe y el directo no escribe en disco. `keepBack(Duration.zero)` deja de guardar también en el canal
  abierto.
- **Qué toca el anillo en disco.** Solo su subcarpeta `directory/rensi-relevo-anillo/`, que crea y marca él
  (`.rensi-relevo-anillo`). Los restos de otra ejecución se borran solo ahí, solo si está la marca, solo
  carpetas con nombre de anillo (`r-<proceso>-<momento>-<n>`), y nunca una con dueño: viva en este proceso,
  con el cerrojo de otro proceso (`propietario`) o creada hace menos de un minuto. Aunque la app dé mal la
  carpeta, nada del usuario se toca.
- **Unidades sin cerrojos** (FAT32, NTFS o FUSE pueden no tenerlos): el anillo funciona igual, sin cerrojo.
  Ahí el barrido no puede preguntar si un resto es de otro proceso, así que decide la edad: se respeta
  mientras se haya escrito en él hace menos de 24 h (un anillo vivo escribe sin parar) y los restos de un
  cierre forzado se barren pasado ese día, no nunca. La edad es la del archivo más reciente de la carpeta.
- **Dos aislados del relevo en el mismo proceso** (tramo B) no se ven por el cerrojo (`fcntl` es por proceso)
  ni por la lista de vivos (es de cada aislado): solo los separa el minuto de gracia. Hoy hay un único
  aislado; quien añada otro debe compartir la lista de vivos o no barrer desde el segundo.
- **`stopRecording` espera hasta 60 s** (la copia de lo ya visto puede tardar 30 s, más 5 s de cola y el
  cierre) y devuelve el tamaño real. Si aun así no llega respuesta devuelve 0, pero `isRecording(url)` sigue
  siendo verdadero hasta que el relevo suelta de verdad el archivo y la conexión: un 0 con `isRecording`
  aún verdadero NO es «nada que guardar» (el archivo se está cerrando); hay que mirar el archivo cuando
  `isRecording` pase a falso.
- **Parar a media copia** de lo ya visto acaba de copiar lo que había hasta ese momento (como mucho 30 s)
  antes de cerrar; si no llega, `grabación aviso` (`motivo: copia_incompleta`). Si el anillo se apaga a media
  copia, al archivo le falta un trozo en medio: `grabación aviso` (`motivo: salto`).
- **`ms`** (en `recording()`, `grabación fin` y `grabación parte`) cuenta también lo de antes (`backlog`).
- **Empezar a grabar con el reproductor ya en pausa**: se le esperan 2 s y se le suelta (`sola`, `pausa`).
- **Partes (FAT32).** Con `maxPartBytes` el relevo parte solo: antes de que un archivo llegue al tope sigue
  en otro, sin cerrar la conexión, cortando en una imagen completa (guarda de margen un octavo del tope, 32 MiB
  como mucho). El tope es duro: si la imagen completa no llega a tiempo, corta en límite de paquete antes de
  pasarse. Un tope menor que `LiveRelay.minPartBytes` (64 MiB) se sube a ese mínimo. Las partes se llaman como `path` con `.partNNN` antes de la extensión (`a.ts`, `a.part002.ts`…)
  y cada cambio se dice con `grabación parte`. El relevo no sabe de sistemas de archivos: el tope lo da la app
  (p. ej. 3,9 GB en FAT32). `rotateRecording` hace lo mismo a petición. `recording().path` y `stopRecording`
  hablan de la parte en curso.
- **Rechazos al reconectar.** Grabando, un 401/403/404 pasajero no acaba la grabación: hacen falta 3 seguidos
  en los intentos espaciados (tras los tres rápidos; unos 10 s rechazando). Al ABRIR (`open`), el primero
  basta.
- **Pedir grabar con el canal abriéndose** espera a que abra (o a que falle) en vez de devolver false. Si
  mientras tanto se llama a `stopRecording` o la respuesta no llega a tiempo, no arranca después.
- **`rotateRecording`** devuelve true cuando se acepta; el cambio real lo dice `grabación parte`.
- **`isRecording(url)`** es cierto desde que se pide una grabación con `open` (la conexión ya es del relevo).
- Parar antes de que haya pasado la primera imagen completa no deja archivo.
- **Sitio libre.** Se mide con `df` al empezar y cada 8 MiB. Si no se puede medir, `reserveBytes` no se puede
  aplicar y se dice una vez: `grabación aviso` (`motivo: espacio_desconocido`).
- **Si el relevo se muere** grabando, sale `grabación fin` con `motivo: error` (y los bytes que tenga el
  archivo).

Eventos por `onRecording`. Todos llevan `url` y `path` (para descartar los tardíos de otra grabación). Salen
también por `onEvent`, sin `url` ni `path` (el reproductor los apunta en el registro; ahí nunca va una
dirección):

| Evento | Datos | Cuándo |
|---|---|---|
| `grabación fin` | `motivo`, `bytes`, `ms` (+ `estado`) | Paró sola. `motivo`: `espacio`, `error`, `lento`, `canal` (solo sin `keepAlive`), `proveedor` |
| `grabación sola` | `motivo` | Se quedó sin reproductor. `motivo`: `cierre` (se fue), `pausa` (no leía), `espera` (sin datos que darle) |
| `grabación enganche` | — | Un reproductor se enganchó al canal vivo |
| `grabación espera` | `ms` | Sin proveedor, reintentando |
| `grabación vuelve` | — | Vuelven los datos |
| `grabación parte` | `path` (la que se cierra), `bytes`, `ms`, `siguiente` | Se siguió en otro archivo |
| `grabación aviso` | `motivo`: `espacio_desconocido`, `copia_incompleta`, `salto` | No se puede medir el sitio libre; o falta algo de lo ya visto |
| `anillo aviso` | `motivo: espacio_desconocido` (sin `path`) | El anillo no puede medir el sitio libre |
| `anillo` | `motivo`: `espacio`, `lento`, `error` (sin `path`) | Lo ya visto deja de guardarse |

Un `grabación fin` con `bytes: 0` después de un `grabación parte` quiere decir que esa última parte no
existe: no llegó a tener nada y se borró.

Por `onEvent`, `directo` (el canal no es un flujo continuo y no pasa por el relevo: no se puede grabar aquí)
lleva `canal` además de `motivo`: el identificador `LiveRelay.channelKey(url)`, no la dirección.

