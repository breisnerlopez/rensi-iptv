# App QA: instalación, siembra, órdenes y balizas

La variante QA es la misma app, con la misma optimización que la de producción
(AOT y R8), pero con otra identidad para que las dos convivan en un dispositivo:

| | App real | App QA |
|---|---|---|
| Paquete | `info.breisner.rensi.iptv` | `info.breisner.rensi.iptv.qa` |
| Nombre, icono y banner | Rensi IPTV | Rensi QA (verde azulado, con «QA» en el banner) |
| Nombre como receptor de casting | Rensi TV | Rensi QA |
| Versión | `x.y.z` | `x.y.z-qa` |
| Órdenes y balizas | no existen | activas |

Las órdenes exigen dos cosas a la vez: compilar con `--dart-define=RENSI_QA=true`
(si no, el compilador elimina el código Dart) y el puente nativo de
`android/app/src/qa/`, que solo se incluye en esta variante.

## Compilar

Flutter no sabe construir un *build type* propio, así que se prepara el proyecto
con Flutter y se invoca a Gradle:

```bash
flutter build apk --config-only --release
cd android
RENSI_QA_KEYSTORE=/ruta/clave.keystore ./gradlew assembleQa \
  -Ptarget=lib/main.dart -Ptarget-platform=android-arm,android-x64 -Psplit-per-abi=true \
  -Pdart-defines=$(printf 'RENSI_QA=true' | base64)
# → build/app/outputs/apk/qa/app-<abi>-qa.apk
```

- Clave: `RENSI_QA_KEYSTORE`, `RENSI_QA_KEYSTORE_PASSWORD`, `RENSI_QA_KEY_ALIAS` y
  `RENSI_QA_KEY_PASSWORD` (o las propiedades de Gradle `rensiQaKeystore`…). Por
  defecto, los valores estándar de una clave debug; sin almacén, la clave debug
  de la máquina. Todos los APK QA deben llevar la misma o `install -r` fallará.
- `versionCode` sale de `pubspec.yaml`. Para instalar un APK más antiguo:
  `adb uninstall info.breisner.rensi.iptv.qa` (borra solo los datos de QA).
- Comparar motores de dibujo: el mismo APK, con `qa_pref qa_motor=skia` (abajo).
- `tool/perf/perf_tv.py SERIE ETIQUETA` mide arranque, Inicio, catálogo, fichas, búsqueda y
  memoria en una TV con la app QA ya sembrada.
- Dependencias solo para pruebas: `"qaImplementation"(…)`, en el lugar marcado de
  `android/app/build.gradle.kts`.

## Reglas para las órdenes

```bash
P=info.breisner.rensi.iptv.qa
A=$P/info.breisner.rensi.iptv.MainActivity
R=$P/info.breisner.rensi.iptv.QaCommandReceiver
```

- **Comillas dobles por fuera y simples por dentro**: la orden la interpreta
  también la shell del dispositivo, y `|` o `&` sin proteger la romperían.
- `am start` trae la app al frente; `am broadcast -n $R …`, con los mismos extras,
  no la mueve (útil para pausar o consultar), pero la app debe estar ya abierta.
- Se pueden encadenar órdenes sin matar el proceso, también después de salir de la
  app con ATRÁS y volver a abrirla (la app emite entonces un `READY` nuevo).
- Los enlaces `rensi://qa/…` van **siempre** con `-p $P`. Android escribe el
  enlace entero en logcat: con credenciales reales usa el archivo, no un enlace.
- Un mismo intent puede llevar varias órdenes; se ejecutan en este orden:
  preferencias, siembra, abrir o reproducir.
- Cada orden termina con la baliza `CMD` (`ok:true`, o `ok:false` y el motivo).

## Sembrar una lista

Crea la lista (o reutiliza la existente si la cuenta es la misma), la deja activa,
se salta la bienvenida y descarga el catálogo. Acaba en Inicio.

```bash
# Xtream: url|usuario|clave[|nombre]
adb shell "am start -n $A --es qa_seed_xtream 'http://10.0.2.2:8799|qa|qa|Panel QA'"
# M3U: url[|nombre]
adb shell "am start -n $A --es qa_seed_m3u 'http://10.0.2.2:8799/list.m3u|M3U QA'"
# Volver a descargar el catálogo de una lista ya sembrada
adb shell "am start -n $A --es qa_seed_xtream '…' --ez qa_refresh true"
```

Con credenciales reales, por archivo. La carpeta existe tras abrir la app una vez;
el archivo se lee al arrancar o al volver la app al frente, y se borra siempre
(si el sistema no dejara, la baliza `SEED` lo dice: `file_kept`):

```bash
adb shell am start -W -n $A
adb push qa-seed.json /sdcard/Android/data/$P/files/qa-seed.json
adb shell am start -n $A
```

```json
{"type": "xtream", "url": "http://…", "username": "…", "password": "…",
 "name": "Panel", "refresh": false, "prefs": {"video_decoder_mode": "auto"}}
```

Con `"type": "m3u"` bastan `url` y `name`.

## Abrir y reproducir

| Extra | Efecto |
|---|---|
| `--es qa_open 'movie\|1001'` | ficha (`movie`, `series`, `live`) |
| `--es qa_play 'movie\|1001'` | reproduce la película o el canal |
| `--es qa_play 'episode\|5001\|2\|3'` | reproduce T2E3 de la serie 5001 |
| `--es qa_play_url 'http://…'` | reproduce una URL cualquiera, haya o no lista |
| ↳ `--es qa_title …`, `--ez qa_live true`, `--ei qa_ms 60000` | título, en directo, posición inicial |
| `--es qa_decoder auto` | modo de decodificador (`auto`, `hw_direct`, `software`…); **queda guardado** |
| `--es qa_surface plano` | salida de vídeo en TV (`plano`, `textura`, `auto`); **queda guardada** y vale desde el **siguiente arranque**: la ventana se crea transparente o no antes de que corra Dart |
| `--es qa_pref 'clave=valor,…'` | preferencias; tipo deducido, `s:` fuerza texto |
| `--es qa_pref qa_letras=false` | remedio automático de letras en blanco (de fábrica, solo en TV MediaTek); `true` o `false` lo fuerzan desde el siguiente arranque, y `s:aviso` detecta sin recrear. Logcat: `RENSI_LETRAS sanas`, `detectado`, `curado` o `sin-curar` |
| `--es qa_pref 'qa_entrelazado_filtro=mezcla'` | con un canal entrelazado que va por copia (`docs/PLANO-VIDEO.md`, regla 20), sombreador que quita el peine: `mezcla` (media con las líneas vecinas) o `campo` (un solo campo); vacío, ninguno. `interlaced_copy=false` apaga el cambio de camino. Logcat: `RENSI_LIVE campos …` y `RENSI_LIVE entrelazado modo=…` |
| `--es qa_pref 'qa_cadence_remedy=nada'` | remedio de la cadencia del directo (`docs/PLANO-VIDEO.md`, regla 21): `nada` lo apaga; `copia`, `ritmo` o `retemporiza` lo fuerzan; vacío (`qa_cadence_remedy=`), el de fábrica. Se lee al crear el reproductor: salir y volver a entrar. Logcat: `RENSI_QA_CADENCIA remedio=… camino=…` al abrir, y `RENSI_LIVE cadencia remedio=…` / `cadencia reancla=… resultado=…` |
| `--es qa_pref qa_free_mb=900` | espacio libre **fingido** (MB) para el retroceso en directo: con menos de 1174 (1 GB + 150 MB) el canal guarda solo en memoria; `-1` vuelve al de verdad. Vale desde el siguiente canal abierto |
| `--es qa_pref 'qa_store=s:presente+fat32'` | almacén **fingido** para «Dónde guardar el retroceso»: `presente` (un USB de mentira en la caché de la app), `ausente`, `lento`, `sin_huecos`, `fat32`, `adoptado`, unidas con `+` (`qa_pref` parte por comas); vacío (`qa_store=s:`), lo de verdad. Pasar a `ausente` con un canal abierto hace de «se sacó el USB». `qa_store_cap_mb=60` baja el tope del archivo para ver el reinicio controlado en minutos. Logcat: `RENSI_LIVE almacen …` (`docs/dev/retroceso-directo.md`) |
| `--es qa_pref qa_vod_cache_secs=30` | cine y series: segundos que mpv lee por delante (`VodCache`; de fábrica 30, admite 5–600; `0` vuelve al de fábrica). Vale desde el siguiente título; al abrir sale `RENSI_CINE cache segundos=… tope=… atras=… prestamo=0\|1 retenido=… origen=qa\|fabrica` |
| `--es qa_pref qa_vod_donate=1` | cine y series: mpv vuelve a prestar a lo ya visto lo que no usa por delante (`demuxer-donate-buffer=yes`, como antes: la caché sube hasta 64 + 16 MiB a los minutos). `0` lo quita. Para comparar la memoria |
| `--es qa_pref qa_vod_hold=1` | cine y series: arranque retenido (no pinta hasta tener 3 s; sin datos, para en vez de ir a tirones). `0` lo quita. No es de fábrica: está para medirlo |
| `--es qa_pref qa_vod_resume_key=1` | cine y series: al abrir retomando, la imagen sale desde la imagen clave anterior al punto guardado (hasta unos 10 s antes) y no en el punto exacto, que obliga a bajar y descodificar ese tramo antes de pintar. `0` lo quita. Vale desde el siguiente título; al abrir sale `RENSI_CINE retomar=clave\|exacto` y, con la primera imagen, `RENSI_CINE retomar imagen=<segundo>`. No es de fábrica: está para medir cuánto se gana |
| `--es qa_pref qa_grabar=1` | enciende **«Grabar»** (función aún oculta: apagada de fábrica; `RecordingGate`): ficha y botón «Grabar», marca REC, «Grabaciones» y el servicio «Grabando». `qa_grabar=0` la apaga. **Tras cambiarlo hay que reiniciar la app** (la marca REC global y sus capas se montan al arrancar). De aparato: no viaja en la copia. Solo la app de pruebas |
| `--es qa_pref qa_relevo_hls=1` | enciende el **relevo HLS** (apagado de fábrica; `LiveRelay.hls`, `docs/dev/retroceso-directo.md`, «Relevo R4»): los canales `.m3u8` pasan por el relevo, y con él valen el retroceso y la grabación. `qa_relevo_hls=0` lo apaga. **Se lee solo al arrancar: tras cambiarlo hay que reiniciar la app** (cerrarla del todo y abrirla; la orden que lo cambia no lo aplica). De aparato: no viaja en la copia. Solo la app de pruebas: en la app publicada no hay forma de encenderlo |
| `--es qa_pref qa_letras_rotas=true` | cada arranque empieza con la hoja de control rota, para ver actuar el remedio; no toca lo que guarda el motor |
| `--es qa_pref qa_letras_perder=400` | el motor pierde **de verdad** las letras que suba en los primeros 400 ms de cada arranque: faltan en pantalla. Con `0`, solo deja listo `glyphs-lose`. Logcat: `RENSI_QA_LETRAS: enganche=2` |
| `--es qa_pref qa_motor=skia` | motor de dibujo: `skia` o `impeller` (el de fábrica); vale desde el **siguiente arranque**. Logcat: `RENSI_NATIVE: motor=…` |
| `--es qa_cmd pause` | `pause`, `resume`, `stop` (volver a Inicio), `state` |
| `--es qa_cmd seek --ei qa_ms 60000` | salta a esa posición |

```bash
adb shell "am start -n $A --es qa_decoder hw_direct --es qa_play_url 'http://10.0.2.2:8799/clips/c1-h264-1080p24.mp4'"
adb shell "am broadcast -n $R --es qa_cmd state"
```

Comparar textura y plano con el mismo APK. En cada reproductor sale `RENSI_SALIDA pedida=… real=plano|textura motivo=…`
(otra vez si un título pasa del plano a la textura):

```bash
adb shell "am start -n $A --es qa_surface plano"; sleep 4   # que dé tiempo a guardarla
adb shell am force-stop info.breisner.rensi.iptv.qa
adb shell "am start -n $A --es qa_play 'movie|1001'"        # logcat: RENSI_SALIDA pedida=plano real=plano
```

Por id solo funciona con listas Xtream. `qa_play` reanuda donde se quedó, como la
app; `qa_play_url` empieza siempre en `qa_ms` (0 por defecto) y no toca el historial.

### Resto de órdenes

`--es qa_cmd <orden>`, con el argumento en `--es qa_arg '…'`:

| Orden | Argumento | Efecto |
|---|---|---|
| `hold` | tecla (`20` o `DPAD_DOWN`) y `--ei qa_ms 3000` | tecla mantenida: repite a los 500 ms y después cada 50. `CMD` llega al soltarla |
| `frame` | `240` | pausa en ese fotograma |
| `audio-probe` | — | baliza `AUDIO`: formato del audio al entrar y al salir de mpv |
| `glyphs` | `--ei qa_ms 4000` (opcional) | baliza `GLYPHS`: letras que el motor dejó en blanco; con ms, deja la hoja en pantalla para capturarla |
| `glyphs-stress` | `--ei qa_ms 60000` | una tanda de letras nuevas por cuadro; baliza `GLYPHS_STRESS` con cuántas se perdieron |
| `glyphs-lose` | `--ei qa_ms 1500` y tamaño del texto (`1.15`) | con `qa_letras_perder` puesta: pierde de verdad las letras nuevas durante ese tiempo y cambia el tamaño del texto, que **queda guardado**, para que las haya; baliza `GLYPHS_LOST` |
| `glyphs-break` | — | rompe la hoja de control: el remedio debe detectarlo y curarlo (una vez por arranque) |
| `glyphs-heal` | igual | recrea antes la superficie de dibujo, que vacía las letras guardadas |
| `texts`, `focusables` | — | lo que hay en pantalla, con rectángulos en dp (en una TV a 1080p, la mitad de los píxeles de la captura) |
| `seed-db` | `películas\|series\|canales\|panel` (todo opcional) | catálogo sintético sin red; por defecto 40000, 5000 y 2900 |
| `tv-rows` | `1` / `0` | publica o retira las filas de Google TV y «Seguir viendo»; responde `ROWS` |
| `locale` | `es` | cambia el idioma |
| `voice-result` | texto | como si se hubiera dictado (con Buscar a la vista; si no, `CMD` da error) |
| `search-probe` | texto | escribe el texto letra a letra en el buscador, sin pantalla: baliza `SEARCH` con los ms de cada letra |
| `keep` | — | marca la lista activa para que `reset` la conserve |
| `reset` | — | borra listas, historial, ajustes y filas; el idioma y el tema en memoria cambian al reiniciar |

**La app QA no publica filas en la TV por defecto**: hay que pedirlo con `tv-rows`.
Solo funciona con una lista Xtream en Inicio.

Las mismas órdenes como enlace: `rensi://qa/play?url=…&title=&live=1&ms=`,
`play?type=movie&id=`, `play?type=episode&id=&s=&e=`, `open?type=&id=`,
`add-playlist?url=&user=&pass=&name=&refresh=1` (sin `user`, M3U), `set-pref?k=&v=`,
`pause`, `resume`, `seek?ms=`, `stop`, `state`, `hold?key=&ms=`, `frame?n=`,
`audio-probe`, `texts`, `focusables`, `seed-db?movies=&series=&live=&url=`,
`tv-rows?on=`, `locale?code=`, `voice-result?text=`, `keep`, `reset`. Los valores van codificados (`%3A%2F%2F`).

## Balizas

`adb logcat -s RENSI_QA` — una línea JSON por evento (`e`). Las URL salen siempre
sin usuario ni clave.

| `e` | Cuándo y qué trae |
|---|---|
| `READY` | app lista: `build`, `abi`, `sdk`, `model`, `tv`, `ms` desde que nació el proceso |
| `SEED` | `state`: `start`, `saved`, `loading`, `done` (con recuentos) o `error` |
| `HOME` | primera vez que se ve Inicio, con los recuentos del catálogo |
| `PLAYER` | `state`: `opening`, `attached`, `first_frame`, `stats` (cada 5 s), `buffering`, `resumed`, `no_video`, `error`, `completed`, `closed` |
| `KEY` | tecla recibida por Flutter: `type`, `key`, `code`. Dentro de un campo de texto los caracteres salen como `texto` |
| `FOCUS` | nuevo foco: `text`, `rect` [x, y, ancho, alto] en dp, `ms` desde la última tecla |
| `NAV` | pantalla abierta o cerrada: `op`, `route`, `current` |
| `SUB` | subtítulo de texto: `startMs`, `shownMs`, `diffMs`, `text` (los de mapa de bits no pasan por aquí) |
| `AUDIO` | respuesta a `audio-probe`: códec, canales, frecuencia y formato de entrada y salida. No mide volumen por canal: el libmpv de la app no trae filtros para ello |
| `FRAME` | cada 5 s si se pintó algo: cuadros `n`, `late` (>16,7 ms) y p50/p90/p99 de `build` y `raster` en ms |
| `MEM` | cada 30 s: memoria residente, en MB |
| `ERROR` | excepción de Flutter |
| `TEXTS`, `FOCUSABLES` | a petición, en partes de 8 elementos |
| `ROWS` | respuesta a `tv-rows`: lo publicado y lo que guarda el lanzador |
| `STATE` | respuesta a `qa_cmd state`: pantalla, lista, recuentos, foco, reproductor y `prefsHash` |
| `CMD` | resultado de cada orden |

`PLAYER` incluye lo que mpv usa **de verdad**, no lo pedido: `vo`, `hwdec`
(pedido), `hwdecCurrent` (en uso; `no` es software), `codec`, `w`, `h`, `pixfmt`,
`fps`, `fpsReal`, `dropVo`, `dropDec`, `avsync`, `ao`, `audio`, `chIn`, `chOut`,
`posMs`, `durMs`. `first_frame` solo sale cuando una salida de vídeo real (no
`null`) ha presentado un fotograma nuevo; se mide cada 100 ms. `stalled`: mpv
lleva 2 s sin contestar (la sonda lee desde otro isolate, así que no congela la
app). `no_video` significa que el sonido avanza y no hay imagen.

## Apertura de un canal en directo, por fases

`adb logcat -s RENSI_LIVE | grep 'apertura fases'`: una línea por canal abierto
(también en la app real, y en el registro de diagnóstico):

```
apertura fases n=1 frio=1 motivo=inicio fin=imagen total_ms=1840 t_ajustes=20
t_relevo=30 t_salida=700 t_cola=705 t_sonido=706 t_abrir=706 t_pedido=760
t_respuesta=1400 t_dato=1410 t_video=1650 t_imagen=1840 relevo_arranque_ms=7
estado=200 conexion_ms=12+15 espera_ms=610 conexiones=2
hilo_max_ms=48 panel_antes=0 panel_durante=0
```

- `n`: aperturas del proceso; `frio=1`, la primera. `motivo`: `inicio`, `zapeo` o
  `reapertura`. `fin`: `imagen`, `plazo` (15 s sin ella), `sin_video`, `otra`
  (se eligió otro canal antes) o `cierre`.
- `t_…`: ms desde que se eligió el canal. Hasta `t_abrir` es la app (ajustes,
  salida de vídeo, cola de sonido); `t_pedido`, el motor llamando al relevo;
  `t_respuesta`, las cabeceras del proveedor; `t_dato`, el primer trozo hacia el
  motor; `t_video`, el decodificador sabe qué vídeo es; `t_imagen`, avanza.
- `conexion_ms` va por conexión (`+` si el proveedor redirige) e incluye
  resolver el nombre;
  `espera_ms` es lo que calla el proveedor con la conexión ya hecha.
- `hilo_max_ms`: mayor retraso del hilo principal durante la apertura.
- `panel_antes` / `panel_durante`: consultas de programación al panel en curso
  al empezar o lanzadas durante la apertura (esperan a la imagen, salvo en una
  `reapertura` o tras 20 s seguidos zapeando; después salen de una en una).
  `epg pedida ms_desde_apertura=` y `epg respuesta ms=` dicen cuándo se pidió y
  cuánto tardó el proveedor.

En banco, `scripts/fake_panel.py --redirect --epg-lock 3` imita a un proveedor
que atiende a la cuenta de una en una: mientras contesta a la programación
(3 s), el canal espera.

## Panel falso y clips

```bash
scripts/make_qa_clips.sh ~/clips                    # necesita ffmpeg
python3 scripts/fake_panel.py --clips ~/clips       # 127.0.0.1:8799
python3 scripts/fake_panel.py --clips ~/clips --movies 40000 --series 5000 --live 2900
```

Acepta cualquier usuario y clave. Películas desde el id 1001, series desde el
5001, canales desde el 9001; los clips se reparten en orden (1001 → `c1`,
1002 → `c2`…). El emulador llega por `10.0.2.2`; en un dispositivo real,
`adb reverse tcp:8799 tcp:8799` y `http://127.0.0.1:8799`.

Los servidores que la app abre hacia la red (emparejar por QR, copia por
enlace, relé de Trakt, permiso de Drive, informe por enlace, archivos del
teléfono para la TV) escuchan solo en las direcciones privadas del aparato
(`LanListener`), ya no en todas las interfaces: **`adb forward` entra por
loopback y ya no llega a ellos**. En el emulador se llega por su dirección
desde dentro; desde el equipo, con una redirección del propio
emulador (`adb emu redir` / `hostfwd`), no con `adb forward`. Sin dirección
privada (CGNAT, IP pública, solo IPv6, Wi-Fi Direct) no abren.

## Límites

- Los desbordes de diseño no se pueden detectar aquí: Flutter solo los comprueba
  en compilaciones debug (los cubren los tests de widget).

- `qa_play` y `qa_play_url` no esperan al PIN de la app: con «Rensi está
  bloqueado» abren el reproductor detrás (en pausa). Es solo de la variante QA.
- Lo abierto con `qa_play_url` puede aparecer como «QA» en «Seguir viendo» hasta
  que Inicio se recargue; para capturas de Inicio, usa `qa_play`.
- Con dos apps QA instaladas a la vez, filtra las balizas por aplicación:
  `adb logcat --uid=<uid> -s RENSI_QA`.

### Del emulador

- En la imagen Google TV API 36 con render por software, mpv no consigue abrir la
  salida `gpu` (`eglCreateContext … EGL_BAD_ATTRIBUTE`): con el decodificador
  `auto` hay sonido y pantalla negra (`no_video`). Con `--es qa_decoder hw_direct`
  se ve la imagen.
- Nada de lo que diga un emulador sobre decodificadores, plano de vídeo, HDR o
  fluidez vale para una TV real.
