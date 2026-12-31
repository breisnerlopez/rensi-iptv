# Ensayo de actualización 2.23.0 → esta rama

`scripts/qa-migracion.sh <serie|->` compila las dos versiones con el mismo paquete
(`info.breisner.rensi.iptv.ensayo`) y la misma clave de pruebas, siembra la vieja con **su propio
código**, actualiza con `install -r` y compara. Sale con error si se pierde algún dato.

- `comun.dart.txt` → `lib/ensayo_main.dart` en las dos: arranca la app real y atiende órdenes por archivo.
- `vieja.dart.txt` / `nueva.dart.txt` → `lib/ensayo_propio.dart`: lo que solo existe en una versión.
- `comparar.py`: compara los volcados y escribe la tabla.

Terminan en `.txt` porque cada una compila solo dentro del árbol de su versión. Ninguna entra en la app.
Los volcados llevan resúmenes, no valores secretos.
