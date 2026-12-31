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
scripts/ci/compilar-qa.sh /tmp/qa.apk
scripts/ci/clips.sh /tmp/clips
SALIDA=/tmp/humo scripts/ci/humo.sh /tmp/qa.apk /tmp/clips emulator-5554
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
