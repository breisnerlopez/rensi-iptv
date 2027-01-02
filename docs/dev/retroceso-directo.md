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
- **El aviso se ve.** Lo que se sabe antes de abrir el canal (no cabe, el USB es lento) se guarda hasta que el
  canal tiene imagen (`LiveShiftHost._ready`; a los 10 s si no llega a tenerla) y en la TV sale por el aviso del
  propio reproductor (`TvToastKind.notice`: hasta tres líneas, 8 s). Antes se daba al preparar el canal, con el
  canal aún cargando, y por un `SnackBar` de 4 s de la página de debajo: en la TV de 65 no se vio y el retroceso
  quedaba en un minuto sin explicación. (Causa probable, no confirmada en la TV: en el banco de pruebas ese
  `SnackBar` sí se ve.)
  Tests: `test/integration/player_live_shift_notice_e2e_test.dart` y `live_shift_notice_real_test.dart`.
- **Sin aviso en cada canal.** Que no cabe se dice una vez; si vuelve a caber en disco y se acaba otra vez, se dice
  otra vez. La guarda es `LiveShiftHost._toldNoSpace` y el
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

## Almacén: dónde se guarda (USB o memoria de la app)

Ajuste «Dónde guardar el retroceso» (`store_place`; viaja en la copia y solo vuelve al mismo modelo de
aparato, `PrefScope.backupPerModel`; «USB» sin ninguna unidad conectada guarda en la memoria de la app, así que
restaurarlo donde no hay USB no deja el retroceso en un minuto; QUÉ unidad es no se guarda nunca). Código: `lib/playback/timeshift/live_store.dart` (`LiveStore`).

| Valor | Qué hace |
|---|---|
| Automático (de fábrica) | El USB si hay uno montado, con sitio y que escriba rápido; si no, la memoria de la app |
| Memoria interna | Siempre la memoria de la app |
| Almacenamiento USB | El USB. Conectado pero sin valer (lleno, lento, falló): NADA se escribe en la interna, el retroceso queda en memoria y se avisa. Sin NINGUNO conectado (p. ej. la copia restaurada en un aparato sin USB): la memoria de la app; Ajustes lo dice y el reproductor avisa una vez por sesión (`LiveShiftNotice.usbMissing`, texto `alm_no_usb`); al enchufar uno, el canal siguiente vuelve al USB |

La línea del ajuste dice dónde se guarda de verdad y por qué (`LiveStore.status`): «Guardando en: USB «…» (52,3 GB
libres)», «Guardando en: memoria interna. No hay ningún USB conectado.», «…El USB escribe demasiado despacio.»…

**Sin permisos.** Solo se usa la carpeta propia de la app en el volumen (`getExternalCacheDirs` para el retroceso,
`getExternalFilesDirs` para grabaciones; lado nativo `StorageVolumes.kt`, método `storage` de `RensiSystemPlugin`). El
USB no se formatea ni se toca fuera de esa carpeta, y la limpieza solo borra `…/cache/live_shift/*`.

### Los tres casos

1. **App en la memoria del aparato + USB extraíble** (lo normal, y lo recomendado). El retroceso va a
   `/storage/<UUID>/Android/data/<paquete>/cache/live_shift/s<pid>_<n>`.
2. **App movida a un USB adoptado.** Su «interna» YA es el USB: no hay nada que elegir y la línea dice «Guardando en:
   almacenamiento USB (adoptado)». Ahí hay `PUNCH_HOLE` (ext4/f2fs) y todo va como en la interna; se le pasa además
   la sonda de velocidad (no hay otra memoria a la que ir: si es lento, en memoria).
3. **App en un adoptado + otro USB extraíble.** Como el caso 1: Automático prefiere el extraíble.

La app NO declara `android:installLocation`: Android no la ofrece para mover a un volumen adoptado, a propósito.
Riesgos de adoptar, por si alguien lo fuerza: el pendrive pasa a ser disco del sistema (cifrado, lento para todo el
aparato), no se puede sacar (la app desaparece hasta volver a ponerlo y no recibe `BOOT_COMPLETED` hasta montarse: se
perderían los recordatorios de la guía reprogramados al arrancar, `ScheduledNotificationBootReceiver`) y, si muere,
se pierde lo que tuviera dentro.

### Capacidades: se PRUEBAN, no se deducen del nombre

Al elegir, en la carpeta de la app del volumen:

| Prueba | Cómo | Para qué |
|---|---|---|
| Huecos | `fallocate(PUNCH_HOLE)` sobre 64 KB | con huecos: recorte de siempre; sin ellos: reinicio controlado |
| Máximo por archivo | `fallocate(KEEP_SIZE)` de un bloque más allá de 4 GB en un archivo vacío: el núcleo contesta `EFBIG` sin tocar el disco si no llega. No se prueba de otro modo (alargar con `ftruncate` reservaría 4 GB de verdad en exFAT): sin respuesta, decide el nombre y, sin nombre, se supone FAT32 | FAT32 → 4 GB − 1 |
| Velocidad | 256 KiB en frío que no cuentan + 3 muestras de 1 MiB, cada una con `fsync`; vale la mediana (`LiveStore.measureWrite`). Si sale baja, otra en el acto y dos más en segundo plano | lento solo si las CUATRO sondas de la ronda quedan bajo 15 Mbit/s (1,79 MiB/s); ver «Cuándo un USB es lento» |

El nombre (`/proc/mounts`, el montaje de `/mnt/media_rw/<UUID>`: las apps ven el volumen detrás de FUSE) solo es una
pista para cuando la prueba de los 4 GB no contesta. Si ni prueba ni nombre dicen nada y no hay huecos, se supone
FAT32 (rotar antes de tiempo, nunca tarde). Y si un archivo deja de crecer con el volumen escribiendo, ese tamaño se
aprende como máximo (`LiveStore.learnFileLimit`).

#### Cuándo un USB es «lento» (`LiveStore.minWriteBytesPerSecond`)

**Qué necesita de verdad el retroceso.** mpv escribe en el archivo lo que recibe del canal, al caudal del canal y
sin `fsync`: las ráfagas (un segmento HLS de 6 s que llega en medio segundo) las absorbe la caché de páginas del
núcleo, así que lo que cuenta es la MEDIA sostenida. Viendo el pasado se lee y se escribe a la vez, pero leer lo ya
escrito en una memoria flash cuesta poco al lado de escribir. Es decir: hace falta escribir, de forma sostenida, el
caudal del canal con algo de margen.

**El caudal no se conoce al decidir** (el almacén se elige antes de abrir el canal, y la medida vale para todos los
canales de ese arranque), así que el mínimo es fijo:

| | Mbit/s | MiB/s |
|---|---|---|
| Canal HD medido (tabla de arriba, ~41 MB/min) | 6 | 0,7 |
| Canal más gordo que se espera (`expectedPeakBitsPerSecond`) | 12 | 1,43 |
| **Mínimo = el más gordo × 1,25** | **15** | **1,79** |
| Mínimo de antes (2,5 MiB/s, puesto a ojo) | 21 | 2,5 |
| 4K de 25 Mbit/s (ni el mínimo de antes lo cubría) | 25 | 2,98 |

El 25 % es poco a propósito: la sonda ya mide por lo bajo (cada muestra paga su `fsync`, cosa que mpv no hace).
Caso real que motivó el cambio: un USB NTFS de 58 GB que midió 2,4 MiB/s en una sola escritura (3,4 veces un canal
HD) se descartaba «por lento» por una décima. Con el mínimo nuevo le sobra un 34 %.

**La sonda, menos ruidosa y más barata.** Antes: una sola escritura de 4 MiB contando crear el archivo; lo primero
que se escribe en un pendrive dormido es lo que más varía. Ahora: 256 KiB en frío que se descartan y 3 muestras de
1 MiB, cada una con `fsync`; decide la mediana (`LiveStore.medianRate`): un tropiezo suelto no hace lento al
volumen, ni un golpe de suerte rápido a uno lento. Total 3,25 MiB (antes 4) por sonda. En un
USB justo en el mínimo tarda ~1,8 s; en el de 2,4 MiB/s, ~1,4 s. Pasados 1,5 s no se empieza otra muestra
(`probeBudget`): uno muy lento se decide con lo ya medido, y a los 6 s sin ninguna muestra vale 0.

**Una sonda lenta no es un veredicto.** Medido en la TV real con ese mismo USB, seis arranques en frío: 11,8 · 8,5 ·
34,0 · **1,4** · 6,7 · 12,0 MiB/s. La mediana de tres muestras no basta: la racha lenta dura 1–2 s (otra escritura
del sistema, la recolección del propio pendrive) y se come la sonda entera; no es reposo (tras 160 s parado dio 34,0
y 6,7). Por eso:

- Si la primera sonda sale bajo el mínimo, se hace OTRA en el acto, dentro de la apertura del canal (más corta:
  no empieza más muestras pasados 0,5 s; y solo si la primera tardó menos de 2,7 s). La racha suele haberse
  acabado: lo normal es que ese mismo canal ya use el USB y nadie note nada.
- Tope DURO: la apertura de un canal nunca espera a las sondas más de 3 s (`probePatience`), sean las suyas o
  unas que ya estaban en marcha. Pasado eso el canal abre con «lento» provisional y la sonda acaba sola en segundo
  plano (una escritura en curso en un USB atascado no se puede cortar; sí dejar de esperarla).
- Si las dos salen bajas, el canal que se abre usa lo que toque (interna en Automático) SIN aviso de «lento»
  (`StoreTarget.provisional`, `midiendo=si` en el registro), y se mide otras dos veces en segundo plano: a los 12 s
  y 33 s después (`probeRetryFirst`, `probeRetryNext`). No se cambia de almacén a mitad de canal.
- Mientras tanto Ajustes dice «Comprobando la velocidad del USB…» (`StoreStatus.probing`, texto
  `alm_why_checking`), no «lento»; y al acabar el último intento el rótulo cambia solo, sin abrir otro canal
  (`LiveStore._verdict` actualiza `LiveStore.status`). Con «Almacenamiento USB» (o en un USB adoptado) ese canal
  queda en memoria, un minuto, y se DICE: `LiveShiftNotice.storageChecking`, texto `alm_checking`. El veredicto
  solo toca el rótulo si es del volumen que se está contando (`StoreStatus.probingVolume`); y si resulta que el USB
  vale, el rótulo lo dice: «El USB va bien: se usará en el siguiente canal.» (`StoreStatus.usbNext`,
  `alm_why_usb_next`), en vez de quedarse en «memoria» sin motivo.
- En cuanto una sonda pasa, el volumen vale. «Vale» dura mientras siga enchufado.
- Lento solo si las CUATRO (`probeAttempts`) quedan por debajo; entonces sí se avisa.
- «Lento» caduca a los 10 min (`slowFor`): el siguiente canal abre una ronda nueva.
- Quien pregunta mientras hay una sonda en marcha (el arranque de la app mide, y el primer canal se abre a la vez)
  espera a esa medida, con el mismo tope de 3 s: ni dos sondas a la vez ni un «lento» de más.
- Desgaste: como mucho 8 sondas (26 MiB) por volumen y hora (`probeHourlyBytes`, dos rondas enteras); agotado el
  cupo vale lo último que se supo. Al lado de los ~2,5 GB/h que escribe el retroceso, nada. El archivo
  (`.sonda-<pid>`, para que dos procesos de la app no se pisen) se borra antes de dar la medida, y el barrido de
  `live_shift` se lleva lo que quedara de un corte de luz (pero no la sonda propia que se está escribiendo en ese
  momento: `LiveStore.probeInFlight`).
- Cada intento deja su línea: `RENSI_LIVE almacen sonda=468A intento=2 escritura_mb_s=11.8 minimo_mb_s=1.8
  resultado=vale` (`reintento`, `lento`, `sin_medir`).

**Si en uso no da abasto** (un 4K en un USB de 2 MiB/s, o uno que se degrada): la escritura de mpv se frena y con
ella la lectura del canal (ver «cero tirones» más abajo). Lo que hay hoy: si el archivo deja de crecer durante 8 s
de emisión, o el motor no contesta 8 s, la sesión da el volumen por perdido (`RENSI_LIVE almacen perdido=escritura`
o `perdido=atasco`), lo deja 15 min en cuarentena y el canal sigue en memoria con su aviso. Lo que NO hay: un
vigilante de «escribe, pero más despacio que el canal» (el archivo crece, la imagen da tirones y nada salta). Si
llega a verse en una TV, ese es el siguiente paso: comparar lo que crece el archivo con lo recibido. Para
calibrarlo ya se apunta el dato, sin decidir nada con él: cada minuto, y al cerrar el canal si la ventana pasa de
10 s, `RENSI_LIVE almacen caudal_mb_s=0.71 recibido_s=60 ventana_s=60 sitio=usb` (lo que creció el archivo por
segundo de reloj, y los segundos de emisión recibidos en ese rato). Ojo al leerlo: es lo que mpv ha entregado al
sistema (puede estar aún en la caché de páginas), no lo ya asegurado en el pendrive; un USB que no da abasto se ve
en `recibido_s` por debajo de `ventana_s` junto a un caudal que cae.

**El tamaño que enseña la fila «Retroceso en directo»** (`liveShiftOptionLabel`, `liveShiftHelp`): donde el
archivo se recorta (con huecos) es una estimación para un canal HD corriente, 45 MiB/min, y se escribe con «≈»
(«15 min · ≈0,7 GB»; un canal más gordo ocupa más, hasta 190 MiB/min). En un USB sin huecos el archivo crece
mientras se siga en el canal hasta su tope (`StoreStatus.budgetBytes`, el `topeMB` del registro), que con sitio de
sobra es grande a propósito (menos reinicios): 3,5 GB en FAT32, 14,4 GB en un NTFS de 58 GB. Ahí la fila dice solo
«15 min» (un «hasta 14,4 GB» suelto asusta a quien eligió 15 min) y el tope va en la ayuda, con el número de
verdad: «Mientras ves un canal puede ocupar hasta 14,4 GB del USB; se libera al cambiar de canal.» (`ret_help_usb`).
Fila y ayuda escuchan `LiveStore.status` y cambian solas con el destino.

**El motivo que se cuenta** cuando ningún USB vale es el del volumen descartado con MÁS sitio libre, no el del
último que se miró: un pendrive con una partición grande lenta y otra diminuta dice «lento», no «pequeño» (y si
la grande está en cuarentena por un fallo, «falló»: también de esa se mira el sitio). Cada
descarte deja su línea: `RENSI_LIVE almacen descarta=usb volumen=468A motivo=usbSlow libreMB=59392`; y la línea de
lo probado trae el mínimo con el que se comparó (`escritura_mb_s=2.4 minimo_mb_s=1.8`).

En ese mismo emulador, a través de la capa FUSE de Android, las tres pruebas contestan (`fs=vfat
max_archivo=4095MB huecos=no escritura_mb_s=25`), mpv escribe su archivo en
`/storage/<UUID>/Android/data/<paquete>/cache/live_shift/…` y, con el tope bajado a 40 MB, rota a los 36.

Todo queda en una línea para leerla en la TV:
`RENSI_LIVE almacen volumen=1A2B fs=vfat max_archivo=4095MB huecos=no escritura_mb_s=6.3`, seguida de
`RENSI_LIVE almacen sitio=usb pref=auto huecos=no libreMB=… topeMB=…` (con `motivo=` si no se guarda donde se pidió).

### Recorte sin huecos: reinicio controlado

El archivo de caché de mpv es uno, solo crece y mpv no puede cambiar de archivo sin reabrir el canal. En FAT32, NTFS
(a través de la capa de Android) y exFAT no se le pueden devolver trozos, así que ocupa «todo lo visto en este
canal» (~2,5 GB/h) hasta que se cambia de canal.

- **Tope** = 25 % de lo libre del volumen elegido, dejando 256 MB (`LiveStore.usbReserveBytes`), nunca más de 16 GB
  y, con máximo por archivo, nunca más de ese máximo menos 512 MB (**3,5 GB en FAT32**). Si no caben dos ventanas
  (1,35 GB para 15 min), el USB no se usa.
- Viendo el directo, al llegar al 90 % del tope se empieza un archivo nuevo: el canal se reabre (corte de ~1 s), mpv
  borra el viejo y lo retrocedible empieza de cero. Aviso «Lo guardado para retroceder empieza de nuevo…».
- Yendo por detrás o en pausa NO se tira lo que se está viendo: al tope se deja de recibir y se rota cuando la
  imagen alcanza el final de lo guardado.
- Cada 15 s se mira lo libre: si otra cosa llena el USB, baja el tope (rota antes) y, sin el mínimo, el canal
  sigue en memoria.

| | Con huecos (interna, adoptado) | NTFS / exFAT extraíble | FAT32 extraíble |
|---|---|---|---|
| Ocupa | ventana × caudal (~0,7 GB con 15 min) | lo visto en el canal, hasta el tope | igual, tope ≤ 3,5 GB |
| Reinicio en el mismo canal HD (6 Mb/s) | nunca | cada ~5–6 h con 58 GB libres | cada ~1,4 h (45 min a 12 Mb/s) |
| Retroceso garantizado | la ventana | la ventana, salvo el rato tras un reinicio | igual |
| No se garantiza | — | conservar lo retrocedible a través del reinicio | igual |
| Llenar el volumen | no | no (tope + margen + vigilancia) | no |

### Si el USB se va con un canal abierto

El canal SIGUE: la caché vuelve a memoria, el canal se reabre una vez, un solo aviso por sesión de la app
(`LiveShiftNotice.storageLost`) y el siguiente canal usa lo que toque (la interna en Automático). El volumen queda
apartado (`LiveStore.markFailed`): si **se fue** (expulsado, arrancado), 30 s, lo justo para no tocarlo mientras
Android lo desmonta, y al volver a estar montado se usa en el siguiente canal; si **falló estando puesto** (escritura,
atasco), 15 min o hasta que se saque y se vuelva a poner. Se nota por cuatro vías:

| Qué pasa | Cómo se nota | Registro |
|---|---|---|
| Android va a desmontarlo (expulsar, o arrancarlo) | `SIGINT`/`SIGTERM` (ver abajo) | `perdido=expulsion-SIGINT` |
| La carpeta ya no está | se mira cada 3 s | `perdido=ausente` |
| La escritura falla (EIO, lleno) | mpv se queda el paquete en memoria y sigue; el archivo deja de crecer 8 s de emisión | `perdido=escritura` |
| El motor no contesta 8 s (parado escribiendo) | el vigilante no recibe respuesta | `perdido=atasco` |

**La señal.** Al desmontar un volumen público, `vold` manda `SIGINT` a los procesos con archivos abiertos en él,
espera unos segundos, repite con `SIGTERM` y, si siguen, `SIGKILL`. Una app corriente no atiende `SIGINT` y muere a
la primera: por eso, mientras haya un canal guardando en un USB extraíble (y solo entonces), `LiveStore.watchEject`
atiende las dos señales y la sesión suelta el archivo en el acto.

Comprobado en un emulador (Google TV API 36) con un volumen público FAT32 de verdad (`sm set-virtual-disk true`,
`sm partition disk:… public`) y `sm unmount` con un canal abierto: `vold: Sending Interrupt to pid …`, 3 ms después
`RENSI_LIVE almacen perdido=expulsion-SIGINT`, el canal se reabre en memoria, el proceso sigue vivo y `vold`
desmonta a los 5 s sin matar a nadie. **Sin verificar en una TV real** (Android 12 de un fabricante, que puede
cambiarlo; y arrancar el pendrive no es lo mismo que expulsarlo): si esa TV mata sin avisar, sacar el USB con un
canal abierto cierra la app. Lo seguro es expulsarlo desde los ajustes de la TV, y así lo dice la ayuda.

**Lo que no se puede garantizar: cero tirones con un USB que se atasca.** mpv escribe su caché en el hilo que lee el
canal, con su cerrojo cogido: si `write` se para porque el pendrive no da abasto, la imagen se para lo que dure esa
escritura. No se puede interrumpir desde fuera. Lo que se hace: la sonda evita los USB lentos de entrada; y si el
motor deja de contestar 8 s se deja ordenado que, en cuanto vuelva, siga sin ese volumen.

### Restos

El barrido (`LiveShiftSession.sweep`, al arrancar y al abrir cada canal) recorre `live_shift` de la memoria de la
app y de cada USB montado: un USB que se enchufa más tarde con restos de otra sesión se limpia en el siguiente canal.

### Para quien graba (`feat/grabar`)

```dart
final folder = await LiveStore.recordingsFolder(StorePref.parse(await storePlace.read()));
// null → graba en la memoria de la app. Si no:
folder.directory     // …/Android/data/<paquete>/files/recordings, creada y con escritura comprobada
folder.maxFileBytes  // 4 GB − 1 en FAT32; null = sin máximo conocido → partir en trozos por debajo
folder.volume        // id (UUID), label, fs
LiveStore.markFailed(folder.volume!.id)   // si la escritura falla: nadie lo usa hasta que se vuelva a poner
```

Solo devuelve un USB montado, que no ha fallado, que no es lento y con sitio (512 MB además del margen). Con
«Almacenamiento USB» y sin unidad devuelve null: una grabación la pide el usuario, mejor en la interna que perderla.
`LiveStore.recordingFolders()` da las carpetas de grabaciones de TODOS los USB montados (para listar lo grabado
aunque el ajuste diga ahora «interna» o se haya enchufado otra unidad).

**Nadie la consume todavía**: `DvrService` sigue grabando en la memoria de la app (o en `rec_location`). Mandar
grabaciones al USB exige antes, en `lib/services/dvr*` (rama de grabar): partir por debajo de `maxFileBytes` (en
FAT32 el archivo deja de crecer a 4 GB); atender `LiveStore.watchEject` mientras haya un archivo abierto (si no,
`vold` mata la app al sacar el USB); y cerrar el trozo cuando el retroceso reabre el canal (avisos `rotated`,
`restarted`, `storageLost`, `noSpace` de `LiveShiftNotice`: llegan ANTES de la reapertura).

### Pruebas sin USB (solo app de pruebas)

`qa_pref 'qa_store=s:presente+fat32'`: `presente` (un «USB» de mentira, carpeta `qa_usb` de la caché de la app),
`ausente` (ninguno, ni los de verdad), `lento`, `sin_huecos`, `fat32` (sin huecos y 4 GB por archivo), `adoptado`.
Cambiar a `ausente` con un canal abierto hace de «se sacó». `qa_pref qa_store_cap_mb=60` pone el tope del archivo
en 60 MB para ver el reinicio en un par de minutos; `qa_free_mb` (arriba) finge el USB casi lleno.

Tests: `test/playback/timeshift/live_store_test.dart` (elección, topes, recorte sin huecos, pérdidas) y
`test/integration/live_shift_usb_real_test.dart` (libmpv de verdad: rotación, USB que desaparece, escritura que
falla con `RLIMIT_FSIZE`, máximo por archivo aprendido).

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


## Relevo R4: canales HLS por el relevo — APAGADO de fábrica

`LiveRelay.hls` (falso de fábrica; es para el tren 3). Solo lo enciende la app de pruebas, con la preferencia
de aparato `qa_relevo_hls=1` (`HlsRelaySwitch`, leída al arrancar: cambiarla exige reiniciar; docs/QA.md); en
la app publicada no hay por dónde. Apagado, nada cambia: una
dirección `.m3u8` ni pasa por el relevo, y una sin extensión que contesta una lista se manda al reproductor con
el 302 y el `directo` de siempre (`test/playback/live_relay_hls_test.dart`, grupo «con el interruptor apagado
nada cambia»: también compara byte a byte un flujo continuo con el interruptor apagado y encendido).

Encendido, el relevo hace de cliente HLS (`lib/playback/live_relay/hls_source.dart`, `hls_playlist.dart`): pide
la lista, elige calidad, baja los trozos MPEG-TS uno detrás de otro y entrega el flujo seguido de siempre, así
que la grabación (R1–R3) vale igual para estos canales. Para el resto del relevo, cada «conexión» es una sesión
del cliente HLS: los reintentos, sus esperas y sus topes son los mismos que con un flujo continuo.

- **Peticiones al proveedor.** Nunca dos a la vez por canal: lista y trozos se piden en fila, por un solo
  cliente. La lista no se vuelve a pedir antes de `TARGETDURATION`, tampoco al reponerse de un fallo; y
  `TARGETDURATION` tiene que estar entre 2 y 30 s: fuera de eso la lista no se sirve (`hls_ilegible`), porque
  de él cuelgan el ritmo de recarga y lo que se aguanta sin datos. Si al recargar faltan más de 6 trozos por
  entregar (la lista ha corrido mucho), no se bajan todos: se salta a los 3 últimos con `discontinuidad`
  (`motivo: hueco`). Topes: lista de 2 MiB, 2000 trozos o 64 calidades y 15 s para llegar entera (una servida a
  goteo se deja); trozo de 64 MiB (por encima se deja de bajar y se salta: `hls_fallo`, `estado: grande`). Cada trozo se pide una vez; si falla, otra en la sesión siguiente, y si el proveedor lo niega dos
  veces se salta (`discontinuidad`, `motivo: hueco`). Si la lista falla, la sesión se acaba y mandan los
  reintentos del canal: a 0, 1 y 2 s (más la espera de la lista) y `fin` (`sin_respuesta`); un 4xx acaba el
  canal (`fin`, `estado`); grabando para seguir sin nadie, los espaciados de R1 (1, 2, 4, 8, 15, 30 s…).
- **Peticiones por minuto esperadas** (T = `TARGETDURATION` = duración del trozo): `60/T` listas + `60/T`
  trozos. Con T = 6 s, 20/min; con T = 10 s, 12/min; con T = 2 s, 60/min. Al abrir: 1 lista (2 si hay varias
  calidades) y 3 trozos. FFmpeg hoy hace lo mismo cuando la lista avanza, pero la vuelve a pedir a T/2 cuando
  no trae nada nuevo (hasta el doble de listas), al abrir pide la lista de TODAS las calidades, y en una
  dirección sin extensión se suma la petición con la que el relevo descubre que es una lista. O sea: igual o
  menos que hoy, nunca más.
- **Calidad.** De una lista con varias, la de más ancho de banda con la que el aparato puede, no la mayor:
  alto hasta `LiveRelay.hlsMaxHeight` (1080 de fábrica: 4K solo si el aparato lo declara), HEVC solo con
  `LiveRelay.hlsHevc`, nunca AV1/VP9, y sin pasar de `LiveRelay.hlsMaxBandwidth` si hay preferencia de calidad
  (0: sin tope). Cableado: con el interruptor encendido el relevo pregunta una vez al aparato
  (`VideoDecoderService.deviceFacts()`, la lista de decodificadores que ya usa la app) y enciende `hlsHevc`
  solo si declara un decodificador HEVC por hardware (`LiveRelay.applyDevice`). Esa lista no dice hasta qué
  tamaño llega cada decodificador, así que el alto se queda en 1080 (4K no se da por declarado) y, sin datos,
  todo queda de fábrica: 1080 y sin HEVC. La app no tiene hoy preferencia de calidad: `hlsMaxBandwidth` queda
  en 0 hasta que exista. La calidad se elige al abrir y no cambia (no es adaptativo).
- **Continuidad.** Aguas abajo los contadores de continuidad salen siempre seguidos (cada trozo puede traer los
  suyos de cero). `EXT-X-DISCONTINUITY` llega como `discontinuidad` (`motivo: hls`); trozos perdidos, como
  `discontinuidad` (`motivo: hueco`). Un trozo cortado a medias se repite y se cose con el `empalme` de siempre
  (`exacto`); al reponerse justo entre dos trozos, `empalme` (`modo: trozo`, nada descartado).
- **Privacidad.** Las direcciones de la lista elegida, de los trozos y de las redirecciones (con sus testigos)
  no se apuntan ni salen en ningún aviso: los avisos nuevos solo llevan números (`hls`: `variantes`, `alto`,
  `kbps`; `hls_fallo`: `que` = `lista`/`trozo`, `estado`). Lo que conteste el proveedor al negar un trozo no
  se lee. Las galletas que da el proveedor (también las de una redirección de la primera petición) se devuelven
  solo al servidor que las puso; con `Domain`, a ese dominio y sus subdominios si quien la pone es de él y no
  es más ancho que su dominio registrable. Ese se calcula a ojo, sin lista de sufijos públicos (`a.b`, o
  `a.co.uk` si el sufijo es de dos letras con un segundo nivel corto); en la duda (`cdn.abc.tv` con
  `Domain=abc.tv`) no se ensancha: vale solo para quien la puso. De otro dominio, no se guarda. Mismo agente de usuario que el flujo continuo; las redirecciones se siguen a mano
  (hasta 5) y los trozos se resuelven contra la dirección final de la lista.
- **A dónde va (SSRF).** Solo `http`/`https` (nunca `file:` ni otro esquema). Con el interruptor encendido,
  TODA conexión del canal (también la primera, y también si luego resulta ser un flujo continuo) sale por
  `HlsNet.connect`, la fábrica de conexiones de su cliente: resuelve el nombre una vez y conecta a esa misma
  dirección. La primera conexión fija la clase de red del origen con la dirección a la que de verdad se
  conectó, una vez y sin volver a preguntar al DNS (un DNS que contesta primero una dirección de fuera y luego
  una de casa no cambia nada). Después, a este aparato (127/8, `::1`), enlace local (169.254/16, `fe80::/10`)
  o red privada (10/8, 172.16/12, 192.168/16, 100.64/10, `fc00::/7`, y las IPv4 de dentro metidas en una
  IPv6: `::ffff:`, la compatible `::a.b.c.d`, NAT64 `64:ff9b::/96` y 6to4 `2002::/16`) solo se
  conecta si el origen es de esa misma clase (hay quien tiene el servidor en casa). Si la lista de la calidad,
  un trozo o una redirección llevan adonde no se puede, NO se manda al reproductor a abrirlo (pediría esas
  mismas direcciones): el canal falla con 502 y `fin` (`motivo: destino`), y en marcha se acaba con ese `fin`.
  Con varias direcciones para un nombre se prueba IPv4 primero y 1,5 s por dirección (la última, lo que quede
  de los 5 s): un IPv6 a medias no tumba la apertura. Si falla el TLS, el enchufe en claro se cierra.
- **Lo que NO cubre** cae al 302 de hoy (lo abre el reproductor) con `directo` y su motivo, y esa dirección ya
  no vuelve a pasar por el relevo en esta ejecución:

  | `motivo` | Qué es |
  |---|---|
  | `hls_fmp4` | Trozos fMP4/CMAF (`EXT-X-MAP`) |
  | `hls_cifrado` | `EXT-X-KEY`/`EXT-X-SESSION-KEY` con método distinto de `NONE` |
  | `hls_audio_aparte` | El audio va en su propia lista (`EXT-X-MEDIA` con `URI`) en todas las calidades que valen |
  | `hls_rangos` | `EXT-X-BYTERANGE` |
  | `hls_vod` | Lista cerrada (`EXT-X-ENDLIST`, `PLAYLIST-TYPE:VOD`) |
  | `hls_baja_latencia` | LL-HLS (`EXT-X-PART`, `PART-INF`, `PRELOAD-HINT`, `SKIP`) |
  | `hls_sin_variante` | Ninguna calidad con la que el aparato pueda |
  | `hls_ilegible` | Sin trozos, `TARGETDURATION` fuera de 2–30 s, de más de 2 MiB / 2000 trozos / 64 calidades, o direcciones que no son HTTP(S) |
  | `hls_no_ts` | Los trozos no son MPEG-TS (por su extensión o por cómo empieza el primero) |

  Si la lista pasa a ser algo de esto con el canal en marcha, el canal se acaba con ese `directo` y al recargar
  lo abre el reproductor (una grabación en curso acaba con `canal`). Si la lista vale pero la de la calidad o el
  primer trozo no contestan: `fin` (`hls_sin_respuesta`) y 504 (o el código), como un proveedor que no contesta.
- **Sin datos entre trozos es lo normal.** En un canal HLS, `espera`, el corte por silencio y el tope sin datos
  no saltan antes de `2 × T + 2 s` (los trozos llegan de golpe cada T); de un trozo que se atasca a media
  bajada (8 s sin bytes) se ocupa el cliente HLS. No se apunta `pausa` entre trozos.
- **Límites conocidos.** `EXT-X-PROGRAM-DATE-TIME` se ignora. Con el interruptor encendido, la primera
  petición de CUALQUIER canal sigue sus redirecciones a mano (para guardar esas galletas), también si luego
  resulta ser un flujo continuo: con el mismo plazo total (5 s la cadena entera), el mismo tope (5 saltos) y el
  mismo final si no hay salida (fallo y 504, nunca un 3xx al reproductor); y sus conexiones pasan por la
  comprobación de red de arriba (un flujo continuo de fuera que redirija a una red privada deja de abrirse). No probado: en Android/TV, con lo ya visto (anillo) ni
  con proveedores reales; el reproductor recibe el contenido a golpes de un trozo, no a ritmo continuo.
