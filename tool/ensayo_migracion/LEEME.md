# Ensayo de actualización desde 2.23.0

    scripts/qa-migracion.sh nueva.apk              # 2.23.0 → ese APK
    scripts/qa-migracion.sh esquema19.apk esquema20.apk   # 2.23.0 → 19 → 20
    scripts/qa-migracion.sh                        # compila HEAD y prueba también restaurar una copia

Necesita un emulador encendido, el SDK de Android, `keytool`/Java y Flutter. Las opciones están en la
cabecera del guion. Siembra 2.23.0 con **su propio código**, actualiza con `install -r` y compara. Acaba en
VERDE o ROJO; tablas, capturas y volcados quedan en `SALIDA`.

- `comun.dart.txt` → `lib/ensayo_main.dart`: arranca la app real y atiende órdenes por archivo.
- `vieja.dart.txt` / `nueva.dart.txt` → `lib/ensayo_propio.dart`: lo que solo existe en una versión.
- `volcado.dart.txt`: lo que se compara. Compara las columnas que tenía 2.23.0, así que un esquema nuevo
  no exige tocar nada.
- `lector.dart.txt`: se instala encima del APK ensayado y lee la base sin migrarla. Un APK ajeno no
  atiende órdenes; por eso con APK no se prueba restaurar una copia (lo cubre
  `test/services/backup/backup_v2_test.dart` con una copia real de 2.23.0).
- `comparar.py`: escribe la tabla.

Terminan en `.txt` porque cada una compila solo dentro del árbol de su versión. Ninguna entra en la app.
Los volcados llevan resúmenes, no valores secretos.
