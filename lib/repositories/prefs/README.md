# Preferencias: una declaración por clave

Cada flujo declara lo que guarda en su propio archivo, `<flujo>_prefs.dart`. Con eso la clave ya viaja en la
copia de seguridad, se valida al restaurar y, si lleva `setting`, la ve la pantalla de Ajustes.

```dart
final traktAutoSync = PrefKey<bool>('trakt_auto_sync', defaultValue: true);
const traktToken = SecretPref('trakt.token', isAccount: true);
final traktPrefs = PrefsFragment('trakt', keys: [traktAutoSync], secrets: [traktToken]);
```

Uso: `await traktAutoSync.read()`, `await traktAutoSync.write(false)`.

## ¿Viaja o se queda?

La pregunta es **de quién es el dato**, no en qué archivo está:

| El dato es… | `scope` | Ejemplos |
|---|---|---|
| Una elección del usuario: vale en cualquier aparato, también las de vídeo, sonido y pantalla | `backup` (por defecto) | idioma, favoritos, sesión de Trakt, `video_decoder_mode`, `afr_mode`, `tv_overscan` |
| Algo que es físicamente de ese aparato: una ruta de su almacenamiento, su nombre en la red, una medida hecha con sus salidas, un valor que allí no se podría deshacer | `backupPerModel` | `rec_location`, `dl_location`, `cast_tv_name`, `audio_delay_ms.`, `volume` |
| Algo que el aparato aprendió, midió o es: identidad, último canal, foco, avisos ya vistos | `device`, con `reason` | `video_decoder_auto_memory`, `cast_device_id` |
| Algo que se vuelve a obtener solo | `cache`, con `reason` | respuestas de TMDb |

- Todo ajuste que el usuario puede cambiar viaja. La única excepción es la sincronización entre aparatos
  (`drive_sync_enabled`): se enciende en cada uno, y lo dice en su `reason`.
- Los ajustes son de la aplicación, no del aparato: `backupPerModel` es la excepción y hay que justificarla
  (`docs/AJUSTES-ENTRE-APARATOS.md`). Con él, de una TV a un teléfono (o a otra TV) el valor viaja guardado e
  inactivo, y vuelve a aplicarse al restaurar en el modelo de origen. **Lo aprendido o medido no cruza nunca**,
  ni guardado.
- Una preferencia que forzada en otro aparato puede dejarlo sin imagen viaja igual, y la valida quien la recibe
  (`lib/services/backup/device_fit.dart`).
- Dos claves que solo tienen sentido juntas llevan el mismo `scope`.
- Si el valor ya lleva dentro el modelo (`remote_bindings_v1`), viaja como `backup` y lo filtra quien lo lee.

## Detalles

- Tipos: `bool`, `int`, `double`, `String`, `List<String>`. `normalize` ajusta o rechaza (null) un valor.
- Es físicamente del aparato (ruta, identidad): `scope: PrefScope.backupPerModel`.
- No es un ajuste, sino estado o caché: `scope: PrefScope.device` o `PrefScope.cache`, con `reason`.
- Claves con sufijo variable: `family: true` y `clave.of(sufijo)`.
- Tabla nueva de Drift: `tables: [BackupTable('mi_tabla')]`, o con `scope` y `reason` si no viaja.
- Un secreto que no puede ir a su propio destino (la sesión de Drive, a Drive): `excludedFrom`.
- El método antiguo (constante en `UserPreferences` + `_backupKeys`) sigue valiendo. Una clave de `deviceLocalKeys`
  necesita además su declaración aquí, con `reason`.
- Datos en un archivo propio (`writeAsString`…) o en `SharedPreferences` de Kotlin: se apuntan en la guarda de
  cobertura, con su motivo.
- Quien compare estados entre aparatos (sincronización) se registra en `RestoreHooks`.
- Un archivo nuevo se añade a la lista de `prefs_registry.dart`.

`test/repositories/backup_coverage_test.dart` recorre `lib/` y falla si algo se guarda sin declararse.
