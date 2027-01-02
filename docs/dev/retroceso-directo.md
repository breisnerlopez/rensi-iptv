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

**El tamaño que enseña la fila «Retroceso en directo»** (`liveShiftOptionLabel`): donde el archivo se recorta
(con huecos) es una estimación para un canal HD corriente, 45 MiB/min, y se escribe con «≈» («15 min · ≈0,7 GB»;
un canal más gordo ocupa más, hasta 190 MiB/min). En un USB sin huecos el archivo crece mientras se siga en el
canal hasta su tope, así que ahí se dice el tope de verdad del volumen (`StoreStatus.budgetBytes`, el `topeMB` del
registro): «15 min · hasta 3,5 GB en el USB». La fila escucha `LiveStore.status` y cambia sola con el destino.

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

## Sin hacer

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
- El directo va siempre a 1,00×: el ajuste «Búfer» (30/60 s) es el tope de lo que se guarda por delante, no un
  objetivo que se persiga. Con la caché en disco, `fw-bytes` y `demuxer-max-bytes` cuentan los dos solo el índice.
- Sin sitio, la vigilancia mira al motor (`file-cache-bytes`), no a la carpeta: mientras mpv siga con un archivo de
  caché abierto, se insiste en reabrir, aunque el archivo ya esté borrado.
- El recorte va por la hora a la que se escribió cada trozo, y lo que se ve se escribió «colchón» segundos antes:
  el margen del recortador es 30 s + el colchón (el elegido o, si es mayor, lo que el motor lleve de verdad por
  delante). Con un margen fijo de 45 s y colchón de 60 s, el extremo de la ventana caía en lo ya liberado (medido
  con libmpv: el salto acababa ~15 s más adelante).
