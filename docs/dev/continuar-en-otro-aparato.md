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
nada, sale. Si oculta o bloquea algo, **no sale** hasta poder clasificarlo; lo ya subido no se retira y nada se
borra en los demás. Al recibir sí se acepta: quien lo envió ya lo filtró con sus reglas.

Un registro mal tipado en el archivo de otro aparato se salta él solo (`SyncCollection.rejected`) y ese aparato
queda marcado como «no se puede leer lo que guardó»; lo demás sigue.

La huella de una fuente es la del envío local (`castSourceKey`). La huella anterior se sigue leyendo y se
convierte (`SyncSources.current`). Una lista sin dirección conserva la anterior.

### Ajustes

Salen del registro de preferencias, no de una lista propia (`docs/AJUSTES-ENTRE-APARATOS.md`): cruza toda clave
que la copia lleva a cualquier aparato (`PrefScope.backup`) y que sea un valor suelto, ni familia ni cuenta.
Hoy son 85, fijadas en `test/services/sync/synced_settings_test.dart`: una clave nueva del registro obliga a
decidirlo. No cruzan las de `SettingsSync.notPersonal` (39, cada una con su porqué): datos atados a una lista o
a un título de ese aparato, control parental, direcciones, Trakt y copia automática, y la instalación.

«Decodificación de vídeo» y «Salida de vídeo» cruzan, y el aparato que las recibe las valida (`DeviceFit`). Si
aquí no valen o el aparato no sabe decir qué es, **se queda con lo suyo** (no se fuerza «Automático» ni se
avisa): así no consta como cambio de este aparato y el otro conserva su preferencia. Es más conservador que la
restauración de una copia, que sí pone «Automático» y avisa.

Un aparato que se suma adopta los ajustes de los demás; no impone los suyos. Tema, color e idioma recibidos se
ven sin reabrir la app (`ReceivedSettings`).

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
| Con el reproductor abierto | no baja nada; lo pendiente de subir conserva su temporizador |
| Tras un fallo de red | 30 s, 1 min, 2 min… hasta 15 min |

Mientras se ve algo el avance se guarda cada 20 s y espera una calma de 30 s que se renueva con cada guardado;
pausar la acorta a 2 s. Pausar en una tele → visible en otra abierta y sin reproducir: 2 s + 45 s + lo que tarden
una subida y una bajada, por debajo del minuto (`drive_sync_devices_test.dart`, a escala 1:20 con temporizadores
reales; no hay reloj simulado porque la pasada escribe en disco y en la base de datos).

**Cuota de Drive.** Una ronda en reposo es una consulta (`files.list`). A 45 s son 80 por hora y 1.920 al día
por aparato que pasara las 24 h con la app a la vista sin reproducir; en un uso de 4 h diarias, unas 320. El
límite publicado de la API de Drive es por minuto (12.000 consultas por minuto por proyecto y por usuario), no
diario: un aparato gasta 1,3 por minuto. El tope de proyecto se alcanzaría con unos 9.000 aparatos a la vista a
la vez; la cifra del proyecto hay que confirmarla en la consola de Google, no se ha comprobado aquí.
En reposo una ronda cuesta **una consulta**: lo de los demás no se vuelve a bajar si no cambió y lo propio no se
sube. Una vez por hora se actualiza una marca para que los demás vean que el aparato sigue vivo.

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
