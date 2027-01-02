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
20. **Un canal H.264 entrelazado no va directo al plano** (`InterlacedCopy`, `lib/playback/interlaced_copy.dart`). Con
    `mediacodec_embed`, el procesado de imagen de la TV (Hisense MediaTek, 084 y 086) se reinicia cada poco y apaga el
    panel 0,3 s: `ForceP is not supported … Stream interlace = 1` → `internalSetMute 1`. Medido en el canal que lo
    daba: 5–8 apagones por tramo con el plano directo, **0 pintando mpv** (`gpu` + `mediacodec`, lo mismo que
    «Hardware con copia»; procesador 44–83 % de 400 frente a 39–77 %), 0 por software (153–225 %). Marcar, quitar o
    juntar los campos en el flujo, declarar la cadencia al códec y el formato de Media3 no lo evitan.
    - **Quién lo ve:** el relevo (`TsFieldProbe`), en la cabecera de secuencia (`frame_mbs_only_flag = 0`), con los
      primeros bytes del canal y antes de que haya imagen. Solo flujos MPEG-TS continuos que pasan por el relevo; un
      canal HLS o con el relevo apagado no se detecta.
    - **Qué se hace:** solo en directo, en el plano de una TV MediaTek, con el decodificador en «Automático» y el ajuste
      «Evitar parpadeos en canales entrelazados» (`interlaced_copy`, encendido de fábrica). La primera vez se remonta
      la salida **una vez** con el canal abierto, sin reabrir el flujo (ni otra conexión con el proveedor); el canal queda apuntado (`interlaced_channels`: un resumen de lista + id, 300 como
      mucho, no viaja en la copia) y las siguientes veces abre ya pintando mpv, también al zapear. Al salir a otro canal se
      vuelve al plano directo. Si un canal apuntado abre progresivo, se olvida y vuelve al directo. Un cambio por
      canal elegido, nunca de vuelta a mitad. Si el cambio a entrelazado llega a mitad de emisión con el usuario en
      pausa o por detrás del directo, no se remonta (`modo=pendiente motivo=retroceso`): queda apuntado.
    - **Registro:** `RENSI_LIVE campos entrelazado=1 alto=… mbaff=… primero=…` (lo que vio el relevo) y
      `RENSI_LIVE entrelazado modo=copia motivo=detectado|recordado` / `modo=directo motivo=progresivo|otro_canal`.
    - **Desentrelazado:** en ese camino el filtro de mpv no actúa (regla 4). Por medir en la TV si la imagen en
      movimiento sale con peine; para compararlo, en la app de pruebas, `qa_pref 'qa_entrelazado_filtro=mezcla'` o
      `=campo` ponen un sombreador que lo quita al pintar (`InterlacedShader`).

21. **Un canal progresivo de 29,97 o 30 imágenes/s (hasta 1080p) se re-temporiza** (`lib/playback/live_cadence.dart`).
    El decodificador de la Hisense MediaTek devuelve, con esas señales, marcas de tiempo repetidas para una imagen de
    cada ~4,6; mpv las presentaba según esas marcas y `vo_mediacodec_embed` las suelta sin hora: dos caían en el mismo
    refresco y una se pisaba (unas 23/s a tirones por el plano directo; por copia se veían las 30 pero con un hueco
    de 67 ms unas 7 veces por segundo). No lo arreglan la pista de cadencia, `video-sync=display-*`, la cola de
    imágenes decodificadas, otra salida de audio ni `framedrop=no`. Remedio de fábrica (`liveCadenceDefault`):
    `retemporiza` = `correct-pts=no`, mpv ignora esas marcas y reparte a 1/fps desde un ancla. Medido (094): 29,99/s,
    0 huecos de 67 ms, por el plano directo (`liveCadencePathDefault`; por copia también, con más procesador).
    Las otras ramas, en la misma constante: `copia` (pinta mpv, regla 20), `ritmo` (0,96×) y `nada`.
    - **Quién lo ve:** el mismo `TsFieldProbe` (`timing_info` de la cabecera de secuencia). Solo H.264 por el relevo.
      Solo se aplica si el `container-fps` del reproductor coincide (±0,02): es la cadencia con la que mpv reparte.
    - **Qué se hace:** solo en directo, TV MediaTek y decodificador en «Automático» (quien elige modo a mano manda);
      4K y 50/59,94 quedan fuera. Se pone SIEMPRE en caliente, con la imagen dos segundos en marcha (`correct-pts`
      surte efecto imagen a imagen y continúa desde la última marca real), nunca antes de abrir: antes de cada
      apertura se escribe `correct-pts=yes`. Se quita al cambiar de canal, si el canal deja de ser de esos, si la
      salida deja de ser la suya (software, otro decodificador) o si deja de ser un flujo TS. `fps` no se escribe: en
      caliente reparte con la cadencia con la que se creó el decodificador (la del contenedor), de ahí el ±0,02.
    - **El ancla:** re-temporizado, mpv ya no sabe la hora real de cada imagen, y nada lo mide (`avsync` compara marcas
      inventadas). Volver a anclar es conmutar: `yes`, 200 ms de imágenes con su marca real, `no`. Sin saltos: vale
      con cualquier colchón y no toca la caché ni el audio; cuesta como mucho un hueco de 67 ms y deja un error ≤33 ms
      que no se acumula. Se hace cada 60 s (`liveRetimePeriod`: acota la deriva a lo de un minuto, ≤40 ms por cadencia
      más 33 ms por imagen perdida), cuando un empalme o discontinuidad del relevo llega a pantalla (por posición:
      respeta pausa y retroceso), al reanudar tras una pausa, tras un salto, si sube `decoder-frame-drop-count` y si
      `avsync` pasa de 80 ms dos segundos. Tope: 6 por minuto (`liveRetimeMaxAnchors`); pasado, el remedio se quita en
      ese canal hasta el siguiente. **La sincronía real de labios solo se comprueba mirando la TV.**
    - **Registro:** `RENSI_LIVE cadencia remedio=retemporiza camino=plano|copia fps=29.97`; después de cada ancla,
      `cadencia reancla=inicio|reapertura|periodo|empalme|reanuda|salto|descartes|desfase resultado=ok|ok_sin_comprobar|sin_lectura|
      fallo`; `cadencia remedio=nada motivo=otro_canal|salida|no_ts|reanclajes|sin_efecto`. Toda negativa de la regla deja
      `cadencia remedio=nada motivo=plano|decodificador|entrelazado|sin_cadencia|alto|cadencia|sin_fps_contenedor|
      fps_contenedor|salida|apertura_sin_acabar fps=… alto=… contenedor=… decodificador=…`, y `remedio=espera
      motivo=sin_marcha|sin_plano` si a los 10 s de elegido no lleva dos de marcha. La cabecera llega antes de que
      mpv sepa la cadencia del contenedor (1,4 s en la TV): se espera hasta 30 s.
    - **App de pruebas:** `qa_pref 's:qa_cadence_remedy=nada'` lo apaga (`copia`, `ritmo`, `retemporiza` lo fuerzan).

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
- **Sin probar en la TV:** HEVC, 10 bits y formatos que no sean 16:9 con `vo=gpu` en el plano. Entrelazado: regla 20.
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
