# Preferencias: una declaración por clave

Cada flujo declara lo que guarda en su propio archivo, `<flujo>_prefs.dart`. Con eso la clave ya viaja en la
copia de seguridad, se valida al restaurar y, si lleva `setting`, la ve la pantalla de Ajustes.

```dart
final traktAutoSync = PrefKey<bool>('trakt_auto_sync', defaultValue: true);
const traktToken = SecretPref('trakt.token', isAccount: true);
final traktPrefs = PrefsFragment('trakt', keys: [traktAutoSync], secrets: [traktToken]);
```

Uso: `await traktAutoSync.read()`, `await traktAutoSync.write(false)`.

- Tipos: `bool`, `int`, `double`, `String`, `List<String>`. `normalize` ajusta o rechaza (null) un valor.
- Depende del aparato (decodificador, pantalla, sonido): `scope: PrefScope.backupPerModel`.
- No es un ajuste, sino estado o caché: `scope: PrefScope.device` o `PrefScope.cache`, con `reason`.
- Claves con sufijo variable: `family: true` y `clave.of(sufijo)`.
- Tabla nueva de Drift: `tables: [BackupTable('mi_tabla')]`, o con `scope` y `reason` si no viaja.
- El método antiguo (constante en `UserPreferences` + `_backupKeys`) sigue valiendo.
- Un archivo nuevo se añade a la lista de `prefs_registry.dart`.

`test/repositories/backup_coverage_test.dart` recorre `lib/` y falla si algo se guarda sin declararse.
