# Plan para partir `lib/widgets/player_widget.dart`

Estado: preparación. Los números de línea son del commit `3df66bc` (4 575 líneas), **antes** de los
parches de decodificador y de controles de TV. Tras integrarlos hay que volver a localizar las zonas
por nombre de método, no por número.

Regla: mover sin cambiar comportamiento. También los defectos de §6 se conservan durante la
partición; se arreglan después, cada uno en su cambio y actualizando su test.

## 1. Mapa del archivo

`PlayerWidget` (56–103) es la interfaz pública y no cambia. `_PlayerWidgetState` (105–4414) es una sola
clase. Las funciones puras y `PlayerBufferingIndicator` (4416–4575) ya están fuera de ella.

| Líneas | Zona | Estado propio | Depende de |
|---|---|---|---|
| 105–301, 606–687 | Campos | — | — |
| 303–340 | Cambio de sesión de casting | `_cast`, `_wasCasting` | motor |
| 342–604 | Ficha TMDb, `seriesId` y cola para el envío a la TV | `_castMeta*`, `_castSeriesId*` | `_queue`, base de datos, `AppState` |
| 689–865 | Pre-búfer y sondeo de rebúfer | `_preBuffer*`, `_preBuffering`, `_tooSlowStreak`, `_midPlay*`, `_lastPreBuffer*` | motor, `setState` |
| 870–1136 | Vistas de carga, atasco, velo y conexión lenta | `_loadClock`, `_loadStage` | reintento, pre-búfer |
| 1138–1382 | Puerta de casting y reenvío | `_castGate*`, `_castCommitted` | `_loadTicker`, navegación, motor |
| 1384–1583 | `initState`: motor, bus de eventos, vigilantes | suscripciones, `_periodicHistoryTimer`, `_liveWatchdogTimer` | casi todo |
| 1585–1685 | `dispose` y liberación del motor | `_playerDisposed` | casi todo |
| 1687–1788 | Salto por número, siguiente episodio, dígitos | `_showNextEpisodePrompt`, `_nextEpisodePromptDismissed` | cola, bus |
| 1790–1829 | Imagen flotante, posición de reanudación | — | historial |
| 1831–1893 | Guardado del historial | `_pending*Duration`, `_savingHistory` | `contentItem` |
| 1895–2063 | Reapertura, extensión caducada, reintento | `_reopenInProgress`, `_triedExtensions`, `_lastGoodPosition`, `_loadTicker` | cola, casting, historial |
| 2065–2093 | Creación del `VideoController` | `_videoController` | preferencia de decodificador |
| 2095–2852 | `_initializePlayer`: preparación, apertura y **16 suscripciones** | todo lo anterior | todo |
| 2854–2936 | Pista «Mantén OK» y ciclo de vida de la app | `_showOkHint` | historial, motor |
| 2939–2968 | Grabación | `_recording`, `_dvrBusy` | motor |
| 2970–3024 | Ajuste de mpv | — | motor |
| 3026–3184 | Salto acumulado, OK corto, mostrar la barra | `_pendingSeekTarget`, `_seek*` | motor, vigilante del directo |
| 3186–3265 | Dibujo de la mini barra | `_seekPos`, `_seekDur` | `_showPausePanel` |
| 3267–3319 | Imagen flotante y cambio de canal con retardo | `_pendingChannelIndex` | cola, bus |
| 3321–3573 | Teclas | `_okHold*`, `_okDownStarted`, `_channelBuffer` | capas, salto, cola, motor |
| 3575–3949 | Lista de canales | `_favoriteChannelIds`, `_previousChannelId` | `PlayerState.queue`, bus |
| 3951–4128 | `build`, contrato de ATRÁS, cierre de capas | `_backExitArmed`, `_showChannelList` | `PlayerState.show*` |
| 4130–4413 | Pila de capas y avisos | `_showPausePanel` | casi todo |

### Estado compartido que cruza zonas

Es lo que hace difícil la partición. Un solo dueño para cada uno:

| Dato | Lo escriben hoy | Dueño propuesto |
|---|---|---|
| `contentItem`, `_queue`, `_currentItemIndex` | `initState`, apertura, lista nativa, cambio de canal, extensión caducada | `PlaybackSession` |
| `_pendingWatchDuration`, `_lastGoodPosition` | posición, lista nativa, guardado | `PlaybackSession` |
| `_seekInProgress` / `_pendingSeekTarget` | salto, casting; los leen 5 sitios | `SeekController.isBusy` |
| `_hasStartedPlaying`, `_preBuffering`, `isLoading`, `hasError` | reproducción, búfer, reintento | `RecoveryController` |
| `_castCommitted` | puerta de casting; lo leen reapertura, vigilante y cambio de canal | `CastHandoff.blocksLocal` |
| `PlayerState.*` (estáticos) y `EventBus` | todos, y también los botones táctiles | se mantienen: son contrato con `player-buttons/` y el receptor de casting |

## 2. Una pieza que falta en la lista original

Sumando las zonas de §1, con las siete piezas previstas el archivo restante queda en unas **1 650
líneas** (estimación), no en menos de 900: el envío a la TV (303–604 y 1138–1382, unas 550 líneas) no
tenía destino. Hace falta una octava pieza, `cast_handoff.dart`; con ella queda en unas **1 100**. Bajar
de 900 exige además sacar las suscripciones al bus de `initState` (unas 150), la grabación y la imagen
flotante. No merece la pena forzarlo dentro de esta serie: mejor aceptar unas 1 100 y decidir después.

## 3. Secuencia

Un cambio por pieza, apilados. Entre uno y otro: analizador y `test/widgets/player/characterization`,
`test/widgets/player_widget_cast_*` y `test/integration/player_*`.

| # | Pieza | Sale | Costura necesaria | Tests que la protegen |
|---|---|---|---|---|
| 1 | `lib/playback/engine/playback_engine.dart` y `lib/playback/playback_session.dart`: interfaces y dobles, sin uso todavía | 0 | Contrato: abrir, pausar, saltar, pistas, y los seis avisos (`started`, `paused`, `progress`, `completed`, `itemChanged`, `error`) | Tests propios del contrato |
| 2 | Creación del controlador de vídeo, detrás de `PlaybackEngine` | 30 | Función `(modo) → controlador`. Debe entrar ya con el parche de decodificador | Falta: hoy ningún test mira qué configuración se elige (§5) |
| 3 | `mpv_tuning.dart` | 50 | Ninguna: función pura de «directo o no» a mapa ordenado | `ajuste_mpv_test` (libmpv real) |
| 4 | `seek_controller.dart` | 150 | Motor por función; `isAlive`, `onTarget`, `onCommitted`. `isBusy` sustituye a los 5 pares de comprobaciones | «salto acumulado» y «salto pendiente»; órdenes de casting en `ciclo_de_vida_test` |
| 5 | `channel_list_overlay.dart` | 375 | Widget con cola, índice, favoritos, anterior y `onPick`/`onClose` | «lista de canales», «lista de episodios» |
| 6 | `player_overlays.dart` | 500 | Widgets sin estado: carga, atasco, velo, conexión lenta, mini barra, siguiente episodio, pista OK, error | `capas_test`, `movil_test`, tabla de «error» |
| 7 | `cast_handoff.dart` (nueva) | 550 | `blocksLocal`, `onStopLocal`, `onLeave`; recibe la cola | `player_widget_cast_handoff_test`, `player_widget_cast_series_id_test`, `cast_gate_offline_test` |
| 8 | `remote_key_handler.dart` | 260 | Interfaz con lo que las teclas **preguntan** (hay cola, capa abierta, en pausa, salto en curso) y lo que **piden** (pausar, saltar, canal, abrir capa) | Las 440 filas de `teclas_*_test` |
| 9 | `recovery_controller.dart` | 400 | Reapertura como función de la sesión; `isBusy` del salto; `blocksLocal`; avisos de cambio de estado | `recuperacion_test`, `recuperacion_tiempo_real_test`, `vigilantes_tiempo_real_test` |
| 10 | `PlaybackSession` real: cola, historial, pistas, suscripciones | 950 | La interfaz de 1 | `ciclo_de_vida_test`; test nuevo de los seis avisos |

3 y 4 son independientes de 2 y pueden adelantarse. 8 va después de 4–6 porque llama a todas. 9 y 10
van al final por ser las que más estado cruzan; **si el tiempo se agota, el punto de parada limpio es
después de 8**, con el archivo en unas 2 600 líneas.

Las piezas de `lib/widgets/player/` no deben importar `player_widget.dart`. Lo que otros importan hoy de
él (`langMatchesPref`, `chooseInitialSubtitle`, `computeReopenStart`, `seekStepForLevel`,
`shouldEscalateSeek`, `PlayerBufferingIndicator`) se reexporta.

### Medido en el ensayo

Rama `refactor/partir-reproductor-ensayo` (no se fusiona; es una referencia): piezas 3 y 4.

- 4 575 → 4 373 líneas; dos archivos nuevos de 45 y 165.
- Los tests existentes y los de caracterización pasan sin modificarlos.
- El ajuste de mpv sale limpio. El salto necesita cuatro funciones de vuelta y una propiedad (`isBusy`).
- Romperlo a propósito hace fallar los tests:

| Rotura | Tests que fallan |
|---|---|
| Confirmar el salto a los 600 ms en vez de 350 | 43 |
| Subir el paso en cada pulsación | 4 |
| Quitar la espera tras el salto | 2 |
| Mismo margen de lectura en directo y película | 1 |
| No descartar el salto al avanzar solo de episodio | 1 (el test se añadió al ver que no fallaba ninguno) |
| No avisar al vigilante del directo tras un salto | 0: el salto solo existe en películas y series |

## 4. Cómo se usan los tests de caracterización

- `test/helpers/player/fake_player.dart`: motor falso. Reproduce la secuencia de avisos medida con
  libmpv real; no simplificarla, varios comportamientos dependen del orden.
- `test/helpers/player/player_bench.dart`: monta el reproductor real y lo maneja con teclas. Solo mira
  textos, widgets, foco y órdenes al motor.
- **Única costura:** `MyAudioHandler.setPlayer` recibe el `Player` antes de abrir nada y el banco le
  cambia el motor ahí. Cuando `PlaybackEngine` pueda inyectarse, se cambia solo `_AudioDePrueba`.
- El foco se reconoce por los nombres de depuración `PlayerRemote` y `PlayerNextEpisode`, y la mini
  barra por su decoración. Hay que conservarlos al mover el código.
- Lo que cambiará a propósito con la capa de controles de TV lleva `[controles]` en el nombre del test y
  el comentario `// CARACTERIZACIÓN: cambiará con «controles»`.

```
# Solo lo que debe seguir intacto tras integrar los controles de TV
flutter test --name '^(?!.*\[controles\])' test/widgets/player/characterization
# Imprimir las tablas reales, para actualizarlas
flutter test --dart-define=CARACT_IMPRIME=true test/widgets/player/characterization/teclas_vod_test.dart
```

Orden al integrar: primero los dos parches; después actualizar las tablas marcadas y revisarlas una a
una; solo entonces empezar a partir, con todo en verde.

## 5. Lo que estos tests no cubren

- **Gestos táctiles de media_kit** (tocar, doble toque, arrastrar, pulsación larga): su `initState`
  dispara un assert en modo depuración. Se comprueba la configuración que reciben, no el gesto.
- **Vídeo**: superficie, decodificador, textura y corrupción. Tampoco qué `VideoController` se crea por
  preferencia; la pieza 2 debe añadir su propio test.
- **Grabación** en curso al cambiar de canal o salir, y persistir la extensión corregida.
- **Imagen flotante** automática al salir (solo se cubre que cierra las capas).
- **ATRÁS**: se simula que, si Flutter consume la tecla, Android no entrega además el «atrás» de la ruta;
  hay tests de los dos casos, pero solo la TV dice cuál ocurre.

## 6. Defectos encontrados al caracterizar

Fijados tal cual en los tests; no se han corregido.

| Defecto | Test |
|---|---|
| La lista de canales y la de episodios no se pueden recorrer con el mando: el foco no entra | `teclas_capas_test`, «lista de canales» |
| «Conexión demasiado lenta»: con el mando no se llega a «Reintentar» ni a «Reproducir ahora» | `recuperacion_tiempo_real_test` |
| Un reintento que no carga en 5 s deja la posición guardada en 0:00 | `recuperacion_test` |
| Saltar de episodio no guarda la posición del que se deja | `ciclo_de_vida_test` |
| El directo se abre dos veces al entrar; confirmado con libmpv real (el servidor recibió una o dos peticiones según la pasada) | `ciclo_de_vida_test`, «abrir» |
| Al abrir un directo que no es el primero, CH▲ va siempre al canal 2 y CH▼ no hace nada | `capas_test`, «índice inicial del directo» |
| Tras cerrar una capa con ATRÁS, el siguiente ATRÁS se pierde: hacen falta tres para salir | `capas_test`, «salir con ATRÁS» |
| En TV, un parón a mitad de una película no enseña aviso si antes no hubo una pausa | `capas_test`, «rebúfer a mitad» |
| El panel de pausa no vuelve al cerrar el panel de pistas | `capas_test`, «panel de pausa» |
| Cerrar la lista tocando fuera deja una capa fantasma que se come un ATRÁS | `capas_test`, «lista de canales» |

## 7. Riesgos

1. **El orden de las suscripciones.** Se registran justo después de `open` y sin esperas en medio; los
   primeros avisos de mpv llegan después. Un `await` nuevo ahí pierde avisos o cambia el orden. Lo vigilan
   los tests de «abrir» y de rebúfer.
2. **`testWidgets` retrasa las suscripciones** cuando el motor es el real: su zona de tiempo falso solo avanza al
   redibujar y se pierden los primeros avisos. Para medir con libmpv, usar `LiveTestWidgetsFlutterBinding`.
3. **Relojes mezclados.** Unas esperas usan `Timer` y otras `Stopwatch` o `DateTime.now()`. No unificarlos
   al mover: cambiaría el comportamiento y los tests.
4. **`setState` desde un controlador** tras desmontar. Cada pieza recibe `isAlive` y cancela sus
   temporizadores en su `dispose`; hay dos caminos de liberación (`dispose` y `detached`).
5. **Estado estático** (`PlayerState`, los paneles raíz). No se toca en la partición.
6. **Otros flujos sobre el mismo archivo.** Sus parches entran antes de la pieza 1 o después de la última.
