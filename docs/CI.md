# Integración continua

| Flujo | Qué hace | Cuándo |
|---|---|---|
| `ci.yml` | análisis y suite completa | PR y subidas a `main`; a mano en cualquier rama |
| `emu-smoke.yml` | humo de la app QA en un emulador de Google TV | `integracion/**`, etiquetas `v*` y a mano |
| `build-qa.yml` | APK QA descargable | solo a mano |
| `build-android.yml` | APK y AAB firmados, solo como artefactos | PR y subidas a `main`; a mano en cualquier rama |
| `release.yml` | **publica** una versión: la app la ofrece a todos | al empujar una etiqueta `v*` |

# Análisis y tests (`ci.yml`)

```bash
gh workflow run ci.yml --ref <rama>
gh run list --workflow ci.yml --branch <rama> --limit 1
gh run view <id> --log-failed
```

La suite se reparte en cuatro trabajos por archivos enteros
(`scripts/ci/fragmento.sh <n> 4` dice cuáles le tocan a cada uno). El resultado
único es el trabajo `analyze-and-test`: verde solo si todo lo demás lo está.

Un test que pasa en una máquina y falla en otra suele depender de lo que hay
instalado, no de la velocidad. Trampas conocidas:

- **`libsqlite3.so`**: los ejecutores la tienen; un Debian sin paquetes `-dev`, no.
  Sin ella, lo que abra SQLite sin `test/helpers/` falla al instante en vez de
  funcionar.
- **yt-dlp**: si está instalado (el paquete `mpv` lo recomienda), libmpv lo lanza
  contra cada dirección que no abre: el servidor de prueba ve peticiones ajenas y
  el error tarda. Para los tests basta `libmpv2`, sin recomendados.
- **PipeWire**: sin su servicio, mpv lo prueba y lo cierra al momento, y a veces
  se bloquea ahí para siempre: el test no falla ni agota su tiempo, y la
  ejecución se queda parada. `SPA_PLUGIN_DIR=/no-hay` evita que llegue a
  arrancarlo; también sirve en local.
- **Isolates y sockets con `testWidgets`**: el reloj es simulado y su respuesta
  solo llega dentro de `tester.runAsync`. Se espera a una condición
  (`pumpUntil`), nunca un número fijo de vueltas, o se sustituye la fuente.

# APK QA (`build-qa.yml`)

```bash
gh workflow run build-qa.yml --ref <rama>                  # armeabi-v7a y x86_64
gh workflow run build-qa.yml --ref <rama> -f abi=armeabi-v7a
gh run download <id> --dir /tmp/qa
```

Sin secretos: Trakt y la copia en Google Drive no se pueden probar con estos APK.
Cada ejecución firma con una clave de usar y tirar, así que `install -r` falla
sobre una app QA de otra procedencia. Se desinstala antes (borra los datos de QA)
o se vuelve a firmar con la clave habitual, que conserva los datos:

```bash
apksigner sign --ks "$RENSI_QA_KEYSTORE" --ks-key-alias androiddebugkey \
  --ks-pass pass:android --key-pass pass:android rensi-qa-armeabi-v7a.apk
```

# Humo en emulador (`emu-smoke.yml`)

Compila la app QA `x86_64`, la instala en un emulador de Google TV (API 36) de un
ejecutor alojado de GitHub y la recorre contra `scripts/fake_panel.py`. No usa
secretos ni contenido ajeno: los vídeos los genera el propio trabajo.

## Cuándo corre

- Al subir a `integracion/**` y con cada etiqueta `v*`.
- A mano: `gh workflow run emu-smoke.yml --ref <rama>`.
- Nunca en las ramas de trabajo. Una subida nueva cancela la anterior de su rama.

GitHub solo ofrece el disparo manual de un flujo que ya conoce: si responde
«workflow not found», el archivo aún no está en `main` ni ha corrido nunca.

## Qué comprueba (`scripts/ci/humo.sh`)

Arranque (`READY`), siembra Xtream, Inicio con catálogo, la cruceta mueve el foco,
ficha de película y de serie, cuatro reproducciones seguidas en el mismo proceso
(H.264 en mp4, HEVC en mkv, episodio, directo en TS), salir con ATRÁS, volver y
reproducir, y ningún cierre (Java o nativo) ni «no responde» en todo el recorrido.
«Reproduce» significa baliza `first_frame`: mpv ha presentado un fotograma.

Las excepciones de Flutter (baliza `ERROR`) se cuentan como aviso, no como fallo.

## Qué no comprueba

- Nada de vídeo real: decodificador, plano, HDR, fluidez, sonido ni memoria. Se
  fuerza `hw_direct` porque con `auto` el emulador da pantalla negra (docs/QA.md).
- El APK de producción, el móvil, actualizar desde una versión anterior, el
  lanzador y el teclado de Android 12, y los 32 bits de las TV.
- El aspecto: las capturas se guardan, pero nadie las compara.

## Resultado y artefactos

El resumen de la ejecución trae la tabla de pasos. El artefacto `emu-smoke-<n>`
lleva una captura por paso (`NN-ok.png`, `NN-FALLO.png`), `logcat.txt`,
`balizas.jsonl` y `panel.log`; `rensi-qa-x86_64`, el APK.

Para comprobar que el humo detecta una app rota (panel sin vídeos y cierre
provocado; tiene que salir **rojo**):

```bash
gh workflow run emu-smoke.yml --ref <rama> -f forzar_fallo=true
```

## En local

Con un emulador `x86_64` ya arrancado, `adb`, `ffmpeg` y el entorno de Flutter:

```bash
scripts/ci/compilar-qa.sh /tmp/qa x86_64
scripts/ci/clips.sh /tmp/clips
SALIDA=/tmp/humo scripts/ci/humo.sh /tmp/qa/rensi-qa-x86_64.apk /tmp/clips emulator-5554
```

Desinstala antes la app QA de ese emulador. `QA_ESCALA=1` deja las esperas sin
margen (por defecto, el doble).

## Cachés

| Clave | Contenido | Se renueva |
|---|---|---|
| `apk-qa-<huella>` | el APK | si cambia algo que se compila (`scripts/ci/huella.sh`); las etiquetas compilan siempre |
| `gradle-qa-…` | dependencias y wrapper de Gradle | con los `.kts`, el wrapper o `pubspec.lock` |
| Flutter y pub | SDK y paquetes | con la versión de Flutter y `pubspec.lock` |
| `avd-google-tv-36-v1` | emulador recién arrancado, con instantánea | subiendo el número de la clave |
| `clips-…` | vídeos de prueba | con `scripts/ci/clips.sh` |

GitHub solo comparte cachés entre ejecuciones de la misma rama y con las de la
rama principal: la primera de cada rama va sin ellas.

La imagen es API 36 porque es la única de TV en `x86_64`: las de API 31–34 son
`x86` de 32 bits, y Flutter no compila para ellas.

# Versión firmada de prueba (`build-android.yml` a mano)

```bash
gh workflow run build-android.yml --ref <rama> -f nombre=2.24.0-rc.1 -f numero=72
gh run download <id> -D <carpeta vacía>     # android-apks, android-aab y SHA256SUMS
```

Se instala encima de la app real porque lleva la misma firma; el flujo falla si no es así.

- **La app no la ofrece nunca.** El actualizador solo lee las versiones publicadas del
  repositorio (`GET /releases`), no los artefactos. La 2.23.0 ni siquiera tiene actualizador.
- **Si hiciera falta publicarla**, solo hay una forma que ningún canal ofrece: una
  prerelease cuya etiqueta no sea una versión (`prueba-…`). Con `v2.24.0-rc.1` la vería
  quien tenga activadas las versiones beta, y `release.yml` la publicaría como final.
  Lo comprueba `test/update/entrega_prueba_test.dart`.
- **`nombre`** lleva siempre sufijo (`-rc.1`): el actualizador compara primero el nombre, y a
  quien tuviera una prueba llamada `2.24.0` no se le ofrecería la 2.24.0 final.
- **`numero`**: mayor que el de la última versión publicada y menor que el de `pubspec.yaml`,
  para que la final se instale encima. Máximo 999: con un APK por procesador, Flutter le
  suma 1000 (armeabi-v7a), 2000 (arm64-v8a) o 4000 (x86_64).
- **Claves de servicios**: se leen de los secretos del repositorio con el mismo nombre que el
  `--dart-define` (`TRAKT_CLIENT_ID`, `TMDB_DEFAULT_KEY`, `GOOGLE_OAUTH_TV_CLIENT_ID`…). Si falta
  alguno, la app compila igual y ese servicio sale sin configurar. El registro solo dice qué
  nombres hay. `release.yml` las pasa igual. `DRIVE_LINK_PAGE_URL` (la página pública para
  vincular Drive con código y QR, ver `docs/dev/drive-sin-pegar.md`) no es un secreto: se lee de
  una **variable** del repositorio con ese nombre.
- Los artefactos de un repositorio público los puede bajar cualquiera con cuenta de GitHub.
- Ensayo de la actualización con la firma real, en un emulador con root:
  `TELE=1 OFICIAL=<apk 2.23.0 publicado> scripts/qa-migracion.sh <serie> <apk firmado>`.
