# Continuar en otro aparato (por el Drive del usuario)

Empiezas una película o un episodio en una tele y en la otra aparece en «Seguir viendo», en su punto. Sin
servidor propio: cada aparato guarda un archivo en el Google Drive del usuario. Nace **apagado**; se enciende en
cada aparato (Ajustes › Google Drive › «Continuar en otro aparato»).

Código: `lib/services/drive/drive_sync.dart` (cuándo y cómo), `lib/services/sync/` (qué y la fusión),
`lib/screens/drive/drive_devices_screen.dart` (pantalla). Nada de esto se ha probado contra el Drive real ni en
una tele: todo corre contra `tool/fake_drive`.

## Modelo

- **Un archivo por aparato** (`rensi-sync-<id>.json`, formato 4). Nadie escribe en el archivo de otro, así que
  dos aparatos a la vez no se pisan y una subida cortada se completa en la siguiente.
- **Por elemento, tres fechas que solo crecen** (`SyncRecord`: cambio, borrado, vuelta) en la hora de Google,
  no en la del aparato: un reloj torcido se corrige con la cabecera `Date` de cada respuesta. Fusionar es
  quedarse con la mayor de cada una: conmutativa, asociativa e idempotente
  (`test/services/sync/merge_properties_test.dart`).
- **Solo borra en los demás lo que el usuario borró a propósito** (`SyncJournal`). Que algo falte aquí, que el
  archivo de otro esté dañado o que sea de una versión posterior no borra nada. Un archivo de formato
  posterior no se lee ni se pisa (tampoco el propio, si se volvió a una versión anterior) y se avisa.
- Lo que un aparato aporta por primera vez se fecha con cuándo se vio, no con cuándo se supo: un título que otro
  aparato quitó después no vuelve porque este se sume más tarde con su copia antigua.
- **Reloj mal al ver.** La corrección de hora se mide al sincronizar. Si el reloj estaba mal cuando se vio algo
  y se corrigió antes de sincronizar, ese avance lleva una fecha equivocada. No se ha resuelto (haría falta
  guardar el desfase con cada avance); está en la ayuda.
- **Versiones antiguas.** La 2.24.1 y anteriores ignoran en silencio el historial y los favoritos que escriben
  las versiones nuevas (otra huella de fuente). Está en la ayuda; no hay aviso dentro de esas versiones.
- **Olvidar no bloquea.** Un aparato olvidado que sigue activo vuelve a aparecer en su siguiente pasada; el
  texto del diálogo lo dice. No hay marca de olvido que el olvidado respete.
- **Salvedad conocida, a favor de no perder**: si al borrar un título otro aparato tenía un cambio suyo aún sin
  subir, ese título puede volver. La app no guarda cuándo se volvió a añadir, solo cuándo se subió.

## Qué viaja

| Viaja | No viaja |
|---|---|
| Avance e historial de cine y series | Directo |
| Favoritos y Mi lista | Fuentes, usuario, clave, direcciones, carátulas de la fuente, PIN, permisos |
| Los ajustes de la aplicación (`SettingsSync.crosses`) | Lo físico del aparato: volumen, retraso del sonido, carpetas, nombre en la red |
| Nombre del aparato y cuándo se vio (marcas del archivo) | Lo que AQUÍ está oculto, bloqueado o es de adultos |

El filtro de lo bloqueado se aplica al subir y al recibir (`SyncPrivacy`) en el historial, los favoritos
(canales incluidos) y Mi lista, y con la app cerrada con PIN no sale ni entra nada. No hay filtro «al pintar»
propio: lo que no entra no está para pintarse.

Un título que no está en el catálogo (se está recargando) no tiene categoría. Si el usuario no oculta ni bloquea
nada, sale y entra. Si oculta o bloquea algo (categorías o canales sueltos), **ni sale ni se guarda al recibirlo**
hasta poder clasificarlo: falla en cerrado y se reintenta. Mientras tanto tampoco sigue en el archivo propio
(si el catálogo se recarga, esos títulos salen del archivo y vuelven al clasificarse); en el aparato no se pierde
y nada se borra en los demás. Lo recibido que espera clasificación no se repite en el archivo propio (`SyncCollection.withheld`) y, si
a los 30 días sigue sin poder clasificarse, se descarta: ya no entra aunque aparezca después (un avance nuevo
de ese título sí). Un episodio se clasifica por su serie aunque esa serie nunca se haya abierto en el aparato.

Fechas: lo de otro aparato fechado más allá de «ahora + 1 día» no se acepta (un 2099 ganaría para siempre).

### Dónde está el archivo y qué alternativa hay

Va en la carpeta visible «Rensi IPTV» del Drive del usuario, sin cifrar, con títulos en claro (la ayuda lo
dice). Alternativa sin hacer: la carpeta oculta de la app (`appDataFolder`). Gana que no se ve ni se toca por
error desde Drive. Cuesta: otro permiso de Google (`drive.appdata`), así que quien ya conectó tendría que volver
a dar permiso; leer de los dos sitios durante la transición y mover lo existente; y el usuario deja de poder ver
o borrar el archivo por sí mismo (solo «borrar datos ocultos de la app» en su cuenta). Sigue sin cifrar: quien
tenga la cuenta lo lee con la API. Estimación: un día de trabajo más pruebas con Drive real, que aquí no hay.

Un registro mal tipado en el archivo de otro aparato se salta él solo (`SyncCollection.rejected`) y ese aparato
queda marcado como «no se puede leer lo que guardó»; lo demás sigue.

La huella de una fuente es la del envío local (`castSourceKey`). La huella anterior se sigue leyendo y se
convierte (`SyncSources.current`). Una lista sin dirección conserva la anterior.

### Ajustes

Salen del registro de preferencias, no de una lista propia (`docs/AJUSTES-ENTRE-APARATOS.md`): cruza toda clave
que la copia lleva a cualquier aparato (`PrefScope.backup`) y que sea un valor suelto, ni familia ni cuenta,
salvo dos listas de excepciones. Hoy cruzan **67**, fijadas en `test/services/sync/synced_settings_test.dart`:
una clave nueva del registro obliga a decidirlo.

**Primera vez que se juntan dos aparatos.** Lo que ninguno ha cambiado desde entonces no se mezcla: cada uno
conserva lo suyo. Cruza lo que el usuario cambie a partir de ahí (`changesToApply`, `firstSeenAt`).

Al ampliarse lo que viaja (se acepta llevar todos, o una versión nueva añade claves) vale lo mismo: lo que ya
estaba puesto no se impone, y lo que el usuario cambió desde la última pasada lleva su fecha y cruza
(`drive_sync_settings_seen` recuerda cómo estaban).

**Aparato sin valor propio.** Si un aparato nunca tocó un ajuste (está de fábrica, sin valor guardado) y otro lo
tiene puesto, lo adopta: no hay nada suyo que conservar. Es deliberado; la regla de «cada uno lo suyo» solo
protege lo que el usuario eligió.

**Quien ya usaba la vista previa de la 2.24.1** compartía seis (`SettingsSync.basic`). Sigue con esos seis hasta
contestar, una vez, a «Tus ajustes también pueden viajar»; «Ahora no» lo deja así. La pregunta nunca sale
encima del arranque ni de un vídeo: espera al bloqueo de la app resuelto, a Inicio pintado y a que no haya
reproductor abierto (`ReceivedSettings.askScopeWhenReady`). Se cambia cuando se quiera
con «Llevar también mis ajustes». Tema, color e idioma recibidos se ven sin reabrir la app (`ReceivedSettings`).

**Atados al aparato** (`SettingsSync.deviceTied`, 18): siguen en la copia de seguridad, no en la sincronía
continua. Una copia se restaura a sabiendas; esto pasaría solo.

| Clave | Por qué no cruza |
|---|---|
| `video_decoder_mode` | Decodificador de cada aparato |
| `video_surface` | Salida de vídeo de cada aparato |
| `interlaced_copy` | Decodificador de cada aparato |
| `index_ahead` | Decodificador de cada aparato |
| `audio_passthrough` | Equipo de sonido de cada aparato |
| `afr_mode` | Pantalla de cada aparato |
| `afr_scope` | Pantalla de cada aparato |
| `tv_overscan` | Pantalla de cada aparato |
| `launch_on_boot` | Arranque de cada aparato |
| `cast_receive` | Qué aparato recibe envíos |
| `external_player_default` | Apps instaladas en cada aparato |
| `dl_quota_gb` | Almacenamiento de cada aparato |
| `live_shift_level` | Almacenamiento de cada aparato |
| `live_buffer_seconds` | Memoria de cada aparato |
| `tv_home_publish_movies` | Lanzador de cada tele |
| `tv_home_publish_series` | Lanzador de cada tele |
| `tv_home_publish_live` | Lanzador de cada tele |
| `tv_home_watch_next` | Lanzador de cada tele |

**No son una preferencia de la persona** (`SettingsSync.notPersonal`, 38):

| Clave | Por qué no cruza |
|---|---|
| `last_playlist` | Identificador de una lista de este aparato |
| `source_order` | Identificadores de listas de este aparato |
| `home_rows` | Filas que dependen de las listas de este aparato |
| `live_hidden_channels` | Canales de una lista de este aparato |
| `live_locked_channels` | Canales de una lista de este aparato |
| `live_list_order` | Canales de una lista de este aparato |
| `live_recent_channels` | Canales vistos en este aparato |
| `epg_overrides` | Canales de una lista de este aparato |
| `subtitle_delay_by_title` | Títulos de una lista de este aparato |
| `skip_intro_by_series` | Series de una lista de este aparato |
| `trakt_matches` | Títulos de una lista de este aparato |
| `tmdb.matches` | Títulos de una lista de este aparato |
| `tmdb.wishlist` | Mi lista viaja como colección propia |
| `recent.searches` | Lo buscado en este aparato |
| `discovery_dismissed` | Avisos ya vistos en este aparato |
| `remote_hint_counts` | Avisos ya vistos en este aparato |
| `setup_card_dismissed` | Avisos ya vistos en este aparato |
| `update_skipped_tag` | Una versión descartada en este aparato |
| `hidden_categories` | Control parental de este aparato |
| `locked_categories` | Control parental de este aparato |
| `parental_grace_min` | Control parental de este aparato |
| `parental_scope` | Control parental de este aparato |
| `xmltv_url` | Dirección de la guía |
| `epg_sources` | Direcciones de la guía |
| `user_agent_global` | Cómo se presenta este aparato al proveedor |
| `trakt_enabled` | Trakt se vincula en cada aparato |
| `trakt_send` | Trakt se vincula en cada aparato |
| `trakt_sync_scrobble` | Trakt se vincula en cada aparato |
| `trakt_sync_history` | Trakt se vincula en cada aparato |
| `trakt_sync_progress` | Trakt se vincula en cada aparato |
| `trakt_sync_watchlist` | Trakt se vincula en cada aparato |
| `backup_auto` | La copia automática es de cada aparato |
| `backup_auto_target` | La copia automática es de cada aparato |
| `drive_backup_auto` | La copia automática es de cada aparato |
| `update_check` | Las actualizaciones son de cada instalación |
| `update_channel` | Las actualizaciones son de cada instalación |
| `tv_standalone_allowed` | Permiso dado en este aparato |
| `dvr_experimental_enabled` | Función experimental activada en este aparato |

## Cuándo sube y baja

| Momento | Espera |
|---|---|
| Al pausar (el reproductor guarda el avance y avisa: `playback_paused`) | 2 s |
| Al terminar o salir de un título | 4 s de calma |
| Un favorito, Mi lista | 4 s |
| Al salir de la app o apagar la tele | 1 s |
| Al abrir la app | 6 s |
| Al volver a la app | ya |
| Ronda, con la app a la vista y sin reproducir | cada 45 s |
| Ronda, en segundo plano | cada 5 min |
| Con el reproductor abierto | solo sube (pausar, salir); no baja ni aplica lo ajeno hasta cerrarlo |
| Tras «demasiadas peticiones» (403/429) | una sola petición, sin ráfaga; espera lo que diga `Retry-After` (hasta 1 h) |
| Tras un fallo de red | 30 s, 1 min, 2 min… hasta 15 min |

Mientras se ve algo el avance se guarda cada 20 s y espera una calma de 30 s que se renueva con cada guardado;
pausar la acorta a 2 s. Pausar en una tele → visible en otra abierta y sin reproducir: 2 s + 45 s + lo que tarden
una subida y una bajada, por debajo del minuto (`drive_sync_devices_test.dart`, a escala 1:20 con temporizadores
reales; no hay reloj simulado porque la pasada escribe en disco y en la base de datos).

La espera tras un fallo no la acortan ni la ronda ni volver a la app; sí lo que pide el usuario (pausar,
«Actualizar ahora»), salvo que el fallo sea de cuota.

**Coste de la ronda.** En reposo se queda en la consulta: no relee historial ni favoritos ni recalcula nada
(`DriveSync._idle`; los ajustes sí se miran, están en memoria). Vuelve a leerlo todo cuando la app avisa de un
cambio, cuando cambia el archivo de otro aparato y, como mucho, cada 5 min (lo que no avisa: bloquear una
categoría, añadir una lista).

**Cuota de Drive.** Cifras oficiales (https://developers.google.com/workspace/drive/api/guides/limits, leídas
el 2027-01-01): la cuota se mide en unidades por minuto, 1.000.000 por proyecto y 325.000 por usuario y
proyecto; «mientras no se superen las cuotas por minuto, no hay límite de peticiones al día». Una consulta
`files.list` cuesta 100 unidades, una descarga 200 y una subida o un cambio de marcas 50.

| | Peticiones | Unidades |
|---|---|---|
| Ronda en reposo (una `files.list`) | 1 | 100 |
| Un aparato a la vista sin reproducir, por minuto (cada 45 s) | 1,33 | 133 |
| Ese aparato, 24 h seguidas | 1.920 | 192.000 (sin tope diario) |
| Pasada con un cambio propio y otro ajeno (lista + descarga + subida) | 3 | 350 |

Por usuario no hay problema (325.000 por minuto contra 133 por aparato). El tope es el del proyecto, común a
todos los usuarios de la app: 1.000.000 / 133 ≈ 7.500 aparatos con la app a la vista y sin reproducir **a la
vez**. Al superarlo Drive responde 403 o 429 y la app reintenta con espera creciente (30 s… 15 min), sin perder
nada. Si el uso se acercara, la palanca es `DriveSyncTiming.poll`.

Lo recibido se guarda 10 s antes (`HistorySync.resumeBack`) y se recuerda de qué aparato llegó
(`HistoryOrigin`): «Desde Salón · hace 5 min» en «Seguir viendo», hasta que se vea algo aquí.

## Contratos con otras ramas

- **Identidad** (con la base de la red local, `docs/dev/servicio-de-control.md` de su rama): fuente única
  `DriveDevice.current()`; nombre elegido → `cast_tv_name` → modelo. La red local la lee, no la escribe.
- **«Mis aparatos» es la única lista de aparatos.** `openDriveDevices(context)` la abre;
  `DriveDevicesScreen.extraRows` admite filas de otras funciones («Conectar el móvil»); `DriveSync.onForget`
  avisa a quien guarde algo más de un aparato olvidado.

## Pendiente de otros

- «Activar también en {aparato}» desde la otra tele: necesita el módulo de red local.

## Decisión abierta para el dueño: cómo se da de alta la segunda tele

**Hoy (conservador):** cada tele pide su propio permiso a Google. La tele enseña un QR que ya lleva el código;
se escanea con el teléfono y se acepta. No se teclea nada, pero hay que hacerlo una vez en cada tele.
Sin comprobar contra Google real: que su página admita el código en la dirección (`?user_code=`). Si no lo
admitiera, la página lo pide y el código sigue en pantalla.

**Alternativa:** que la primera tele le pase su permiso de Drive a la segunda por el canal cifrado de la red de
casa («OK en la otra tele» y listo).

- Gana: alta en un paso, sin teléfono.
- Riesgo: el permiso (un testigo de renovación) deja de ser de un solo aparato. Quien controle un aparato ya
  conectado a la red de casa, o lo estuviera hace meses, podría pedirlo; retirar el acceso de una tele ya no
  se puede hacer por separado en la cuenta de Google (las dos usan el mismo); y un fallo en el canal local
  expondría el acceso a las copias de seguridad del usuario, no solo al historial.
- Si se elige: solo entre aparatos conectados en esa misma sesión, con confirmación en las dos pantallas, y
  nunca hacia un teléfono.

## Marcas de una fila del historial

Otra parte de la app puede poner marcas a una fila del historial (nombre →
entero; qué significan es cosa suya) y hacer que lleguen a los demás aparatos
sin tocar la fila. Van en su propia colección, `history_marks`, con la misma
clave que la fila y su propia fecha.

- `HistoryMarksSync.marks`: da las marcas que hay ahora en este aparato
  (lista local, id local, fecha local de la fila marcada, marcas).
- `HistoryMarksSync.onMarks`: recibe las que llegan, ya con los
  identificadores y la fecha de la fila de este aparato. Puede repetir.
- `HistoryMarksSync.changedEvent`: para avisar de un cambio de marca que no
  vino con un cambio del historial.

Una marca es de una sesión: lleva la fecha de la fila a la que se puso. Solo
se publica mientras la fila de aquí siga siendo esa sesión y solo se entrega
donde la fila también lo es (dos segundos de margen). Si allí la fila ya es
posterior, la marca se descarta; si aún no ha llegado, espera hasta un mes.
Así una marca nunca mueve un avance ni una fecha. Las marcas de lo oculto o
bloqueado no salen, como su fila. No existe «quitar la marca» en los demás:
deja de publicarse, pero lo entregado no se retira. Un aparato con una
versión anterior ignora la colección.
