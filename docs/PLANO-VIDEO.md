# Vídeo en el plano de hardware de la TV

Estado: `video_surface = auto` usa el plano **solo en TV MediaTek** (`isMediaTekTv` en Dart y `MediaTekTv` en Kotlin, con
la misma tabla de prueba); en el resto, textura. Ajustes › Reproducción › «Salida de vídeo» lo cambia. La ventana
nace opaca o transparente según el ajuste: pasar a «Plano» puede pedir reiniciar la app; volver a «Textura», no.
Si el plano falla con un título, ese título sigue en textura (en MediaTek, por software en el plano) hasta que se cierre la app (`RENSI_SALIDA … motivo=`).
Diagnóstico enseña la salida real del último vídeo.

## Qué es

Hoy el fotograma decodificado entra en una textura de Flutter y la GPU lo escala. Con el plano, el
decodificador entrega el fotograma a una `SurfaceView` nativa que va **debajo** de la vista de Flutter, y
el compositor de hardware la escala y la procesa. Flutter pinta los controles encima y deja un hueco.

| Pieza | Dónde |
|---|---|
| Vista, geometría en píxeles, cadencia y huella del fotograma | `videoplane/VideoPlaneView.kt` |
| Enganchar y soltar mpv en el ciclo de vida de la `Surface` | `videoplane/MpvPlaneBinding.kt`, `ColaMpv.kt` |
| Montaje en la actividad y canal con Dart | `videoplane/VideoPlaneHost.kt` |
| Puente con libmpv sin pasar por Dart | `src/main/cpp/rensi_mpv.c`, `videoplane/MpvNativo.kt` |
| Controlador (sustituye a `VideoController`) | `lib/playback/mpv_plane_controller.dart` |
| Hueco y subtítulos de texto | `lib/playback/plane_view.dart` |
| Decisión textura/plano, geometría y respaldo (Dart puro) | `lib/playback/video_surface_strategy.dart`, `plane_geometry.dart`, `plane_fallback.dart` |
| Fila de Ajustes | `lib/playback/video_surface_setting_tile.dart` |

## Reglas que no hay que romper

1. **Nunca un `VideoController` y un `MpvPlaneController` sobre el mismo `Player`**: el primero reescribe
   `wid`, `vo` y `vid`. Para volver al plano tras un respaldo se cierra antes la `VideoDecoderSession`, que deja
   mudo al `VideoController` que queda (media_kit guarda uno por reproductor).
2. **Orden de propiedades al enganchar:** `vo=null` → `wid` → `hwdec` → `vo=mediacodec_embed` → `vid=auto`.
   Al soltar: `vid=no` → `vo=null` → `wid=0`, y solo después se borra la referencia a la `Surface`. Si el
   título no tiene audio: `vo=null` → `hwdec=no` → `wid=0` (sin ninguna pista mpv lo daría por terminado).
3. **mpv suelta la superficie antes de que `surfaceDestroyed` vuelva**, y lo hace Kotlin en un hilo propio.
   Dart no puede: su hilo de interfaz es el hilo principal, el mismo que está esperando.
4. `deinterlace` va en `no` con el plano: el filtro de mpv no lee búferes de MediaCodec.
5. El modo de transparencia de la vista de Flutter se fija al crear la actividad: cambiar el ajuste exige
   volver a abrir la app.
6. Lo que el plano no sabe reproducir (`plane_fallback.dart`) se reabre en la misma posición. Si
   `motivo.needsSoftware`, con `vo=gpu` y `hwdec=no`: la textura directa tiene los mismos límites.
7. **El reproductor no se destruye hasta que `MpvPlaneController.dispose` termina.** «cerrar» contesta cuando
   mpv soltó de verdad, aunque tarde; media_kit lo espera por `platform.release`. Con mpv atascado se
   queda sin destruir (fuga) en vez de liberarse mientras se usa (SIGSEGV).
8. **Nada de `getProperty`/`setProperty` desde Dart con el vídeo abierto:** son síncronas y paran el hilo
   principal. Se lee con `leer`, por la misma cola que el cierre.
9. El hilo principal espera a mpv solo en `surfaceDestroyed` y al destruir la actividad, 2,5 s como mucho; si
   vence, las esperas siguientes no se hacen hasta que la cola avance.

10. Dolby Vision perfil 5: se detecta en MP4 y TS (no en MKV) y solo se avisa; ninguna salida de esta mpv da sus colores.
11. **Vigilancia durante todo el título** (`MpvPlaneController.blocked`), un latido cada 2 s: tres sin respuesta =
    mpv mudo (solo reiniciar el proceso libera el códec; `RENSI_DEC bloqueado salida=plano motivo=mpv_mudo`).
    Con mpv contestando se mira qué avanza:

    | Posición | `audio-pts` | `demuxer-cache-duration` | Es | Qué hace |
    |---|---|---|---|---|
    | quieta | quieto | menos de 1 s | corte de red | aviso «Sin datos»; vuelve solo |
    | quieta | quieto | 1 s o más | parado con datos | a los 10 s reabre; si se repite, textura |
    | quieta | avanza | da igual | imagen perdida | a los 10 s reabre; si se repite, textura |
    | avanza, con `avsync` en 0 **y la misma imagen en la superficie** | avanza | da igual | imagen perdida | a los 30 s reabre; si se repite, textura |
    | avanza, sin primera imagen | avanza | da igual | no llega la imagen | a los 8 s, textura |

    En directo hay 10 s más de margen tras cada enganche. La reapertura se repone tras 5 min avanzando bien.

    `avsync` en 0 no basta: mpv lo da con seis decimales y un vídeo sano da 0 en algunos fotogramas y,
    tras un salto, el latido de 2 s puede caer siempre en uno (los clave suelen ir cada 2 s). Hasta la
    2.24.1 bastaba, y se reabrían vídeos sanos. Ahora, solo si vale 0, se compara la huella de la superficie
    (`PixelCopy`) entre latidos; si no se puede leer, no se reabre.
    Con `cache-pause=no`, `paused-for-cache` no se activa nunca. `estimated-frame-number` y los contadores de
    fotogramas tirados no sirven: el primero sale de la posición y los otros no cambian. Límite: mpv solo sabe lo que
    entrega al códec; si el compositor de la TV deja de pintar, nada de esto lo ve.
12. **Quien cierra usa `close()`, no `dispose()`:** espera 4 s como mucho y, si vence, marca
    `VideoDecoderSession.processStuck`, compartido con la textura: el título siguiente no abre otro códec encima.
    No hay liberación forzada: quitar la `Surface` no rescata a mpv (visto en la TV), y el plano no retiene imágenes.
13. **Subtítulos de imagen.** El libmpv de la app no trae decodificador de PGS: ninguna salida puede mostrarlos.
    `EngineFeatures` se lo pregunta a la biblioteca; la pista sale apagada en el selector («No compatible en este
    aparato»), nunca llega al motor y, si es la única, se avisa. VobSub y DVB sí tienen decodificador: por el idioma
    guardado solo se eligen pistas de texto; elegidos a mano, hasta 1080p pasan el título a software y por encima se
    rechazan. En TV MediaTek se rechazan siempre.
14. **El respaldo vale para un título.** El siguiente vuelve al hardware, salvo que falle por el mismo códec y perfil.
    El plano respeta `video_decoder_mode` y lo aprendido por `DecoderMemory`.
15. **En TV MediaTek, el software va por el plano** (`vo=gpu`, `hwdec=no`, `MpvPlaneController.software`): visto en la
    TV de 65 con imagen perfecta, mientras que por textura sale azul o negro. Ahí pinta mpv, así que hay que decirle el
    tamaño de la superficie (`android-surface-size`). Con «Textura» puesta a mano no se ofrece.
16. **En TV MediaTek nada cae a textura si el hardware falla:** HEVC insiste una vez, después se decodifica por
    software en el plano, y si tampoco (o pasa de 1080p) sale un error con «Intentar de nuevo». Solo si la superficie no
    engancha se usa textura, y nunca con HEVC, que ahí se bloquea (2 de 8 aperturas). Con «Textura» puesta a mano, el
    aviso de bloqueo ofrece pasar a «Automática».
    Con el error a la vista mpv queda parado (`_held`): zapear, reelegir o reintentar montan antes el plano y
    vuelven a tener su reintento. Nunca sonido sin imagen.
17. **Con `vo=gpu` y en pausa, un tamaño nuevo se dibuja tres veces** (`MpvPlaneBinding.mide`): el primer dibujo cae en
    el búfer que EGL ya tenía con el tamaño viejo y, sin más fotogramas, se quedaba recortado (061). mpv ignora un
    valor igual al que tiene, así que entre medias se le da uno distinto.
18. **«Software» elegido a mano con más de 1080p** se reproduce, pero avisa: en la TV de 65, 4K de 10 bits perdió 348
    cuadros en 24 s (061). El respaldo automático nunca lo intenta.
19. **No decidas nada con `estimated-frame-number` ni `container-fps`:** hay archivos que no declaran la cadencia, y mpv
    deja entonces el primero en 0 con la imagen a la vista. De ahí salía el `no_video` de la sonda QA.
20. **Canales entrelazados con la marca mezclada** (084). Un canal H.264 1080i trae a ratos unos tres fotogramas
    anunciados como progresivos; el decodificador de la TV MediaTek pasa la marca fotograma a fotograma y la cadena de
    imagen se reinicia dos veces: un tercio de segundo en negro con el sonido siguiendo (`MI_PQ … Queue interlace`,
    `DispLink internalSetMute` en el registro del televisor). mpv no ve esa marca con `hwdec=mediacodec`, no tiene
    opción de filtro de flujo, y no hay clave de MediaCodec que lo evite: el arreglo va en el **motor propio**
    (`tool/motor/`, solo armeabi-v7a). La opción nueva `vd-lavc-bsf` pone delante del decodificador el filtro
    `h264_rensi_campos` (`tool/motor/ffmpeg/`), solo en directo (`lib/playback/interlaced_marks.dart`):

    | Modo | Qué hace |
    |---|---|
    | `off` | sin filtro |
    | `mira` (de fábrica) | cuenta los cambios de marca y los apunta; no cambia un byte |
    | `marca` | los fotogramas anunciados como progresivos se anuncian como dos campos, si el flujo admite campos y o están codificados en campos o van más entrelazados que progresivos |
    | `quita` | quita el SEI de temporización en los flujos que admiten campos: el decodificador decide solo |
    | `junta` | en un canal de campos sueltos (PAFF), los dos campos de cada fotograma van al decodificador en un solo paquete con la hora del primero (FFmpeg los da por separado y el segundo sin hora: MediaCodec lo recibe con hora 0) |
    | `pts` | sin juntar, el campo sin hora lleva la del anterior más lo que dura un campo |

    Un canal progresivo de verdad (`frame_mbs_only_flag = 1`), HEVC o cualquier cosa que el filtro no entienda pasan
    byte a byte. En `RENSI_LIVE`, al momento de cada cambio: `entrelazado si marca_cambia n=4 prog=12 cod_cambia=0
    est_cambia=7 campos=… mbaff=… cuadros=… sin_sei=… img=… arreglados=… modo=…` (`n`, cambios de la marca anunciada;
    `cod_cambia`, cambios entre entrelazado y progresivo en la codificación; `est_cambia`, cambios entre campo suelto,
    cuadro MBAFF y cuadro entero; `sin_sei`, imágenes sin SEI de temporización; `entran`/`salen`, paquetes que
    recibe el filtro y el decodificador; `sin_pts`, los que llegan sin hora; `unidos`, fotogramas juntados). Lo que va en la codificación no lo
    arregla ningún filtro.
    En la app de pruebas se cambia sin reinstalar: `set-pref?k=qa_entrelazado&v=off|mira|marca|quita|junta|pts`, y vale desde
    el canal siguiente. Con la libmpv de media_kit no hay filtro ni aviso, y la app va como antes.
    Ojo: el registro de FFmpeg (`av_log`) solo llega a la primera instancia de mpv del proceso (`common/av_log.c`,
    `log_mpv_instance`); por eso el filtro deja su informe en una opción y es mpv quien lo escribe (`vd`).
    **Medido en la TV de 65 (086):** el canal que falla es de campos sueltos, uniforme (`est_cambia=0`, `sin_sei=0`,
    `sin_pts=0`); ningún reinicio coincide con un cambio en el flujo, y ni `marca`, ni `quita`, ni `junta` lo evitan.
    Lo que cambia es cómo lo ve el decodificador o la salida. Para eso hay otras dos órdenes, apagadas de fábrica
    (`lib/playback/output_trials.dart`), que también valen desde el canal siguiente:

    | Orden QA | Qué hace |
    |---|---|
    | `set-pref?k=qa_formato&v=cadencia` | el formato de MediaCodec lleva `frame-rate` (FFmpeg no lo pone y el decodificador adivina la cadencia) |
    | `set-pref?k=qa_formato&v=media3` | además `priority=0`, `max-width`, `max-height` y `operating-rate`, como Media3 |
    | `set-pref?k=qa_salida_hora&v=si` | cada fotograma va a la superficie con su hora (`mediacodec-embed-timed`), no «cuanto antes» |

    Con cualquier otro valor (`off`, `no`) se apagan. `Surface.setFrameRate` ya se hace siempre (`VideoPlaneView.kt`).
    Cómo medir, en un tramo con reinicios y alternando para no confundir rachas, 2 min cada una:
    `mira` → `qa_formato=cadencia` → `mira` → `qa_formato=media3` → `mira` → `qa_salida_hora=si` → `mira` → las dos
    juntas. En cada tanda: nº de `ForceP is not supported, Queue interlace = 0` y de `internalSetMute 1 "legacy pq…"`,
    y en `logcat` la línea de `CCodec` con el formato configurado, para comprobar que `frame-rate` llega.
    Sin aparato: `tool/motor/muestra_entrelazado.py`, `tool/motor/prueba_campos.sh` y
    `test/integration/interlaced_marks_libmpv_test.dart`.

## Decodificador × salida en TV MediaTek

Medido en la TV de 65 (022): **lo que mpv pinta (`vo=gpu`) en una textura de Flutter sale en negro**, decodifique quien
decodifique, y sin error. En el plano, el mismo `vo=gpu` da imagen perfecta. Por eso la textura solo se usa con el
hardware directo. Lo fija `test/playback/output_matrix_test.dart`.

| «Salida de vídeo» | «Decodificador» | Lo que hace la app (`vo` + `hwdec`) | ¿Se ve? |
|---|---|---|---|
| `auto` | `auto` | plano, `mediacodec_embed` + `mediacodec` | sí (013, 017) |
| `auto` | `hw_direct` | plano, `mediacodec_embed` + `mediacodec` | sí (013, 017) |
| `auto` | `hw_copy` | plano, `gpu` + `mediacodec` | sí (022, variante 8, H.264 1080p) |
| `auto` | `software` | plano, `gpu` + `no` | sí (022, variante 7, H.264 1080p) |
| `plano` | `auto` | plano, `mediacodec_embed` + `mediacodec` | sí (013, 017) |
| `plano` | `hw_direct` | plano, `mediacodec_embed` + `mediacodec` | sí (013, 017) |
| `plano` | `hw_copy` | plano, `gpu` + `mediacodec` | sí (022, variante 8, H.264 1080p) |
| `plano` | `software` | plano, `gpu` + `no` | sí (022, variante 7, H.264 1080p) |
| `textura` | `auto` | textura, `mediacodec_embed` + `mediacodec` | sí, pero puede bloquearse con HEVC (012) |
| `textura` | `hw_direct` | textura, `mediacodec_embed` + `mediacodec` | sí, pero puede bloquearse con HEVC (012) |
| `textura` | `hw_copy` | textura, `mediacodec_embed` + `mediacodec` | como `auto`: esa opción no se ofrece |
| `textura` | `software` | textura, `mediacodec_embed` + `mediacodec` | como `auto`: esa opción no se ofrece |

- **Automático + Automática** es plano con hardware directo. Si falla: software en el plano (hasta 1080p) y, si tampoco,
  error con «Intentar de nuevo».
- **«Hardware con copia» no copia aquí:** `hwdec=mediacodec-copy` sale en negro por textura (022, variante 5) y no se ha
  probado en el plano; se usa la variante 8, que decodifica igual y pinta mpv.
- **Combinaciones que la app no usa:** textura con `gpu` + `no` y con `gpu` + `auto-safe`: negro.
- **Sin probar en la TV:** HEVC, 10 bits, entrelazado y formatos que no sean 16:9 con `vo=gpu` en el plano.
- En otros chips nada cambia: `gpu` va por textura. Una TV que solo parece MediaTek por sus códecs va por textura, y ahí
  «Software» pide confirmación y se pregunta si se ve (`SoftwareTrial`).

## Pruebas

- `flutter test test/playback` (controlador contra libmpv real y lado nativo simulado).
- `cd android && ./gradlew :app:testQaUnitTest --tests '*videoplane*'` (orden, límites, cierre atascado).
- `android/app/src/test/puente/probar.sh`: el puente C contra una libmpv de mentira, en el equipo.

## Sondas QA

Compilar: `rensi-qa-build <árbol> sonda -- -Ptarget=lib/qa/sondas/main_sondas.dart`

`adb shell "am start -n info.breisner.rensi.iptv.qa/info.breisner.rensi.iptv.sondas.<Actividad> --es url '<URL>' <extras>"`

| Sonda | Actividad | Extras |
|---|---|---|
| S0 textura (lo de hoy) | `SondaFlutterActivity` | `--es ruta textura` |
| S3 ExoPlayer, referencia | `SondaExoActivity` | |
| S3b ExoPlayer bajo Flutter | `SondaFlutterActivity` | `--es motor exo --es modo <modo>` |
| S4a mpv sin Flutter | `SondaMpvActivity` | |
| S4b mpv bajo Flutter | `SondaFlutterActivity` | `--es modo superficie\|intermedia\|textura\|hibrida`, `--ez impeller false` |

**S4d, varias aperturas en el mismo proceso** (S0, S3, S3b, S4a, S4b): `--ei aperturas N`, `--es url2 '<URL>'`,
`--el inicio2_ms N`, `--ei apertura_ms N`, `--ei entre_ms N`. En S0, `--es cierre directo|ordenado`
(`lecturas_sync` solo existe hasta el APK 914fc479f0: `lib/` ya no admite lecturas síncronas de mpv). Balizas `APERTURA`, `APERTURA_RESULTADO`, `CERRADO`, `CIERRE_COLGADO`,
`HILO_PRINCIPAL_BLOQUEADO`, `SERIE_FIN`.

**S4e, bloqueos por minuto**: S4d con aperturas largas, `--ei copia_ms 13000 --ei latido_ms 1000 --ez capas false`
(sin capas Flutter solo pinta con cada fotograma, como la app con los controles ocultos). `BLOQUEO` = 8 s sin avanzar;
`SERIE_FIN reproducido_ms=` da el tiempo útil. En S0 cada LATIDO trae `ui_gpu_p50_us` (dibujo), `tex_retenidas` y
`tex_en_cola` (imágenes que la textura no ha devuelto al decodificador).

**Software sin imagen en MediaTek:** `--es hwdec no` en S0 usa `vo=gpu`, como la app; `--ez surface_texture true` cambia
el `ImageReader` de Flutter por `SurfaceTexture`; `--es vo gpu` en S4a y S4b dibuja con mpv sobre el plano.
Resultado en la TV (pedido 022): por textura todo sale en negro, también con `SurfaceTexture` y con
`opengl-glfinish=yes`, así que no era la valla del `ImageReader`. En el plano, `vo=gpu` se ve bien: ver «Decodificador × salida en TV MediaTek».

Van **mudas** salvo `--ez sonido true`. Opciones de mpv: `--es mpv 'opcion=valor;opcion=valor'`.

Comunes: `--ei muestra_ms N`, `--el inicio_ms N`, `--ei latido_ms N` (5000; 0 lo apaga), `--ez muestra false`,
`--ez capas false` (Flutter sin nada encima), `--es hwdec …`.

Balizas: `adb logcat -s RENSI_SONDA`. Nunca contienen la URL.
