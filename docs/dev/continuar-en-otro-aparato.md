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
- **Salvedad conocida, a favor de no perder**: si al borrar un título otro aparato tenía un cambio suyo aún sin
  subir, ese título puede volver. La app no guarda cuándo se volvió a añadir, solo cuándo se subió.

## Qué viaja

| Viaja | No viaja |
|---|---|
| Avance e historial de cine y series | Directo |
| Favoritos y Mi lista | Fuentes, usuario, clave, direcciones, carátulas de la fuente, PIN, permisos |
| 16 ajustes personales (`UserPreferences.driveSyncedKeys`) | Lo físico del aparato (`driveDeviceBoundKeys`) |
| Nombre del aparato y cuándo se vio (marcas del archivo) | Lo que AQUÍ está oculto, bloqueado o es de adultos |

El filtro de lo bloqueado se aplica al subir y al recibir (`SyncPrivacy`), y con la app cerrada con PIN no sale
ni entra nada. Diferencia deliberada con el envío por la red de casa: un título que no está en el catálogo (se
está recargando) **sí** sale; darlo por privado lo haría desaparecer y volver en cada recarga.

La huella de una fuente es la del envío local (`castSourceKey`). La huella anterior se sigue leyendo y se
convierte (`SyncSources.current`). Una lista sin dirección conserva la anterior.

## Cuándo sube y baja

| Momento | Espera |
|---|---|
| Al guardar el avance: pausar, terminar, salir de un título | 4 s de calma (30 s con el reproductor abierto) |
| Un favorito, Mi lista | 4 s |
| Al salir de la app o apagar la tele | 1 s |
| Al abrir la app | 6 s |
| Al volver a la app | ya |
| Ronda | cada 5 min |
| Tras un fallo de red | 30 s, 1 min, 2 min… hasta 15 min |

Mientras se ve algo el avance se guarda cada 20 s y la espera de 30 s vuelve a empezar: solo vence al pausar.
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

- Derivar los ajustes del registro y retirar `driveSyncedKeys`: después de `test/copia-mando-completo`
  (`docs/AJUSTES-ENTRE-APARATOS.md` de esa rama). Regla preparada: cruza toda clave del registro que viaje a
  cualquier aparato (`PrefScope.backup`), sea un valor suelto (no familia, no cuenta) y no esté en la lista de
  «no es un ajuste de la persona» (datos atados a una lista o a un título, direcciones, avisos ya vistos); lo
  recibido de otro aparato pasa por `device_fit.dart` igual que al restaurar una copia. Hasta entonces cruza la
  lista cerrada de 16, con su guarda en `test/services/sync/synced_settings_test.dart`.
  Condiciones del revisor de esa rama, que la regla debe cumplir: `volume` no cruza nunca (puede dejar mudo el
  destino); `audio_delay_ms.` solo para salidas con nombre propio; `video_decoder_mode` y `video_surface` solo
  con validación en destino («Automático» con aviso si no se pueden validar). Hoy ninguno de los cuatro cruza
  (`driveDeviceBoundKeys`).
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
