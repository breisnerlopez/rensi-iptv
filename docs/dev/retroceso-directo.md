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

`LiveRelay.hls` (falso de fábrica; nadie lo enciende aún: es para el tren 3). Apagado, nada cambia: una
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
