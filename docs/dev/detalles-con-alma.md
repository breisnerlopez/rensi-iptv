# Detalles con alma — guía de desarrollo

Diseño aprobado: «Detalles con alma» (propuesta del equipo de producto, 2027-01-01).
Este documento es lo que necesita quien programe una pieza: la puerta única, las
reglas que no se negocian, lo que se leyó en el código y los presupuestos.

## La puerta única: `lib/alma/alma.dart`

Desde fuera de `lib/alma/` **solo** se importa `package:rensi_iptv/alma/alma.dart`.
(Única excepción: lo que corre antes del primer fotograma —`lib/design/`, por
`RensiDisplay.load()`— importa la puerta pequeña `alma/arranque.dart`, que solo trae
`AlmaSwitches` y no arrastra la regla de privacidad, el filtro de Inicio ni la base.)
No tiene widgets, temporizadores, oyentes ni E/S: funciones puras que devuelven una
frase o `null` («mejor un hueco que una frase falsa»).

```dart
final alma = Alma.of(context);            // idioma y formato 12/24 h del aparato
alma.endsAt(restante, speed: 1.25);       // «Termina a las 23:47» · «Termina a la 1:05» · «Termina mañana a las 0:12» · null
alma.end(restante, speed: v);             // AlmaEnd(at, time, tomorrow, form) para frases propias
alma.duration(d);                         // «1 h 34 min» · «2 h» · «38 min» · null
alma.episodesLeft(n, total: suma);        // «Te quedan 2 episodios · 1 h 34 min» · null si n ≤ 0
alma.leftOff(h.lastWatched);              // «Lo dejaste el martes por la noche» · null con < 12 h
alma.seenAgo(h.watchedAt!);               // «La viste hace un año» (solo películas)
alma.ago(fecha);                          // AlmaAgo(unit, n, days): para frases propias
alma.hora(t); alma.now();                 // hora formateada; reloj (siempre local)
Alma.hourForm(hora); alma.horaForma(t);   // 'one' | 'other': «a la 1:05» / «a las 2:05» (también AlmaEnd.form)
Alma.permite(AlmaPieza.hora);             // LA regla: ¿se enseña ahora una pieza de esta clase?
```

### La regla, una sola: `Alma.permite(AlmaPieza)`

> El bloqueo de la app calla lo que lleva título; las horas, no. Todo lo nuevo obedece
> a su interruptor. La hora de fin que ya existía en la cabecera del reproductor de TV
> se muestra siempre.

| `AlmaPieza` | Qué es | Interruptor | Con la app bloqueada |
|---|---|---|---|
| `hora` | una hora de reloj nueva: ficha, Inicio, pausa, velocidad, temporizador, siguiente episodio, táctil | `alma_detalles` | se enseña |
| `titulo` | una frase sobre un título o el historial: «lo dejaste…», «te quedan…», saludo | `alma_detalles` | calla |
| `sorpresa` | un huevo de pascua | `alma_huevos` | calla |
| `juego` | la sala de atrás y sus juegos | `alma_juegos` | calla |
| — | «Termina a las…» de la cabecera de TV (`tv_transport.dart`, ya existía) | ninguno: siempre | se enseña |

Es el **único punto de consulta** (`lib/alma/detalle.dart`). Nadie mira
`AlmaSwitches.now.detalles` ni `AppLock` por su cuenta, ni define su propio
«¿está encendido?». Tres formas de usarla, todas la misma regla:

1. Las frases de `Alma` ya la aplican: `endsAt`/`end` como `hora`; `episodesLeft`,
   `leftOff` y `seenAgo` como `titulo`. Devuelven `null` si no toca, así que una frase
   pintada por descuido fuera de la compuerta tampoco sale.
2. `AlmaDetalle(pieza: AlmaPieza.hora, builder: …)` para lo que se pinta (no llama al
   `builder` si no toca, y deja la marca `AlmaVisible` que buscan las pruebas).
3. `Alma.permite(AlmaPieza.hora)` para lo que cada pieza calcule por su cuenta.

`duration`, `ago`, `hora` y `hourForm` solo dan formato o datos y no miran nada. Si un
título concreto puede nombrarse es otra pregunta: `AlmaPrivacy` (abajo).

**Nunca lanzan.** `end` descarta en `double`, antes de redondear, todo lo que no sea un
plan: sin duración, velocidad que no es un número positivo (0, negativa, NaN, infinita),
o un final a más de 48 h o pasado mañana. `duration` devuelve `null` a partir de 1000 h.
Hay pruebas con los extremos (`Duration` máxima, `1e-300`…).

**Textos con hora:** `rep_ends_at(time, hour)` y `alma_ends_tomorrow(time, hour)` llevan
la forma de la una: en español y portugués es «a la 1:05». Quien escriba una frase nueva
con hora añade el mismo `{hour, select, one{…} other{…}}` y le pasa `AlmaEnd.form`,
`alma.horaForma(t)` o `Alma.hourForm(texto)`. Ninguna pieza escribe su propia expresión
regular para esto.

### Repintado: cuándo se recalcula

- **Sin oyentes.** `AlmaSwitches.now` ya es correcto al pintar (ver «Interruptores»):
  no hace falta pasar de apagado a encendido en el primer pintado, ni un
  `addListener`, `ValueListenableBuilder` o `WidgetsBindingObserver` para esto.
- **`endsAt` no va en el tic del segundo.** La hora de fin cambia una vez por minuto: se
  calcula al pintar la pantalla o el rótulo, no dentro de un `builder` que se repinta
  cada segundo con la posición. En el reproductor, si el rótulo vive junto a la
  posición, que el texto solo cambie cuando cambia el minuto.
- **Que la hora no envejezca con la pantalla quieta, sin temporizadores:**
  `AlmaFresca` (`lib/alma/fresca.dart`). Envuelve la zona con los elementos enfocables
  y la hora, y vuelve a llamar al `builder` con un `Alma` recién hecho cuando se pulsa
  una tecla del mando con el foco dentro, cuando el foco entra o sale, y cuando la ruta
  vuelve a estar delante; solo repinta si cambió el minuto. Quien ya tenga su
  `onFocusChange` (táctil, foco programado) llama a `AlmaFresca.refrescar(context)`.
  No se queda con ninguna tecla ni entra en el recorrido del foco.
  **Envuelve una zona pequeña** —una ficha (botones y línea de hora) o una fila de
  Inicio—, nunca la pantalla entera: al cambiar el minuto se repinta todo lo que hay
  dentro del `builder`.

  ```dart
  AlmaFresca(builder: (context, alma) => Column(children: [
    botones,
    if (alma.endsAt(restante) case final hora?) Text(hora),
  ]))
  ```
  Con la pantalla quieta y nadie tocando el mando no hace nada: la hora se corrige en
  cuanto alguien actúa. Única excepción con temporizador del diseño: A2, en pausa.
- `Alma.of(context)` es barato (dos búsquedas en el árbol): se crea en el `build`, no se
  guarda en un campo.

- **Reloj inyectable:** `Alma(loc: …, hora: …, now: () => fijo)`, `Alma.of(context, now: …)`
  o `withClock(Clock.fixed(…), …)` del paquete `clock` (es el reloj por defecto).
- **Frases nuevas:** cada autor añade las suyas en el ARB de su flujo y un método en su
  archivo de `lib/alma/` (`reloj.dart`, `hechos.dart`…), reexportado desde `alma.dart`.
  Nunca se pegan trozos: un mensaje ICU entero por frase (`select`/`plural`).
- **Prefijo de textos:** `alma_` es de los cimientos (`lib/l10n/src/alma/`). Relojes del
  reproductor: `rep_`; fichas: `fic_`; Inicio: `nav_`/`dsc_`, como hasta ahora.

### Interruptores: `AlmaSwitches`

Tres `PrefKey<bool>` (`lib/repositories/prefs/alma_prefs.dart`), de Ajustes ›
Apariencia, grupo «Pequeños detalles», y que viajan en la copia:
`alma_detalles`, `alma_huevos`, `alma_juegos`.

```dart
Alma.permite(AlmaPieza.titulo)          // lo que usan las piezas
AlmaSwitches.now                        // lo leído (correcto desde el primer fotograma)
await AlmaSwitches.read()               // releer: lo hacen ya el arranque, Ajustes y la restauración
```

- **Nada a medias:** una fila no se enseña hasta que haya algo detrás (`awaitingConsumer`
  en `lib/screens/settings/registry/external_entries.dart`). Hoy las tres tienen fila:
  `alma_detalles` (relojes, fichas, Inicio y «Tu año»), `alma_huevos` (las sorpresas de
  la ficha y de «Tu año») y `alma_juegos` (la sala de atrás, con «A oscuras»). El grupo
  se rotula «Pequeños detalles» y lo encabeza la fila «Tu año». Quien añada una clave
  con fila regenera el inventario
  (`UPDATE_INVENTORY=1 flutter test test/screens/settings/settings_inventory_doc_test.dart`).
- **La primera lectura ya viene hecha.** `RensiDisplay.load()` —que `main` llama antes
  de pintar, y el flujo de restauración al terminar— lee los tres junto con sus propias
  preferencias (el mapa ya está en memoria: ninguna E/S nueva, y `main` sigue sin
  nombrar «alma»). `AlmaSwitches.now` es correcto desde el primer fotograma
  (`test/alma/primera_lectura_test.dart`). Solo si nadie hubiera leído cuenta todo
  como apagado. Esa lectura nunca lanza (`AlmaSwitches.readOrFactory()`): si las
  preferencias no se pueden leer, el arranque sigue con los valores de fábrica.
- Cambiarlos en Ajustes refresca `AlmaSwitches.now`, y restaurar una copia (o
  deshacer la restauración) también (`test/alma/restauracion_test.dart`).
- Nadie consulta `AlmaSwitches.now` directamente para decidir si pinta: `Alma.permite`.
- **Todo lo nuevo obedece a su interruptor, también las horas nuevas.** Solo la hora
  de fin que ya existía en la cabecera del reproductor de TV se muestra siempre
  (decisión de producto del 2027-01-01; corrige la sección D del diseño, que decía que
  los relojes A1–A7 no dependían de ningún interruptor).

### Privacidad: `AlmaPrivacy` (el «fondo seguro»)

Una sola regla decide si un título se puede **nombrar** (o enseñar su carátula) fuera
de su sitio habitual: saludo de Inicio, «Tu año», entradas, juegos.

```dart
final p = AlmaPrivacy(homeFilter, live: liveRules);   // foto; sin E/S
p.silent                                   // app bloqueada o incógnito en marcha: nada con título
p.canMention(playlistId: …, type: …, categoryId: …, title: …, hasCover: …)   // hasCover es obligatorio
p.canMentionItem(playlistId, contentItem)  // también canales (necesita `live`)
p.mentionable(playlistId, filas, await homeFilter.categoriesOf(playlistId, filas))
```

No inventa criterio; aplica los que ya existían:

| Caso | Se nombra | Regla reutilizada |
|---|---|---|
| Categoría oculta, con candado o de adultos (con o sin PIN dado) | no | `HomeFilter.isPublic` |
| Título que por sí solo es de adultos | no | `isAdultTitle` (`lib/utils/adult_content.dart`) |
| Canal oculto o con candado | no | `LiveRules.isHidden` / `isLocked` (los conjuntos de `LiveRules.publishable`) |
| Categoría desconocida o vacía (la fila ya no está en el catálogo) | no | como `CastPrivacy.shareable` |
| Sin título o sin carátula propios | no | diseño, sección E |
| App cerrada con PIN (`AppLock.locked`) | nada | se mira en cada consulta, sin oyentes |
| Sesión en incógnito en marcha (`PlayerState.incognito`) | nada | ídem; además el incógnito no escribe historial |

Los detalles **dentro de la ficha del propio título** (A15, A16…) no pasan por aquí:
a la ficha ya se llegó pasando el candado. En Inicio, si el título no pasa, la frase
va sin título o no sale.

`HomeFilter.categoriesOf` son las mismas consultas que ya hace `HomeFilter.watched`;
se llama en la carga de la pantalla, nunca al pintar. Devuelve la categoría por
**tipo e id** (`DiscoveryLibrary.watchKey`): una película y un episodio pueden llevar
el mismo número en el proveedor, y antes la categoría de uno tapaba la del otro
(también en «Seguir viendo»; corregido, `test/alma/colision_ids_test.dart`).

**Vida de la foto.** `AlmaPrivacy` no se entera de lo que se oculte o bloquee después
de crearla. Vive lo que una carga de pantalla: se crea con el `HomeFilter` de esa carga
y se tira con ella; no se guarda en un campo estático ni se pasa a otra pantalla. Inicio
ya rehace su `HomeFilter` cuando cambian los ajustes. El bloqueo de la app y el
incógnito sí se miran en cada consulta. `HomeFilter.debug` es solo para pruebas (una
aserción lo rechaza fuera de `flutter test`).

## Dudas del retador, respondidas por lectura

### 1. ¿`watchedAt` se actualiza al terminar un título por segunda vez? — **Sí, se mueve.**

`WatchHistoryService.saveWatchHistory` (`lib/services/watch_history_service.dart`):

```dart
watchedAt: history.isFinished
    ? history.watchedAt ?? history.lastWatched          // terminado AHORA
    : history.watchedAt ?? saved?.watchedAt ?? (…)       // a medias: conserva
```

El reproductor crea la fila sin `watchedAt` (`_historyRow` en `player_widget.dart`),
así que cada guardado con la posición en zona de «terminado» (95 %, ver
`lib/utils/resume_position.dart`) pone `watchedAt = ahora`. Lo fija ya una prueba:
`test/services/watch_history_service_test.dart`, «sigue visto al reabrirlo…»
(termina el día 1, lo vuelve a terminar el día 4 → `watchedAt` = día 4).

Consecuencias para las frases:

- Mientras se vuelve a ver **sin acabar**, `watchedAt` conserva la fecha anterior
  (A16 puede decir «La viste hace un año» durante el segundo visionado).
- Al **acabar otra vez**, la primera fecha se pierde: hay una fila por título.
  A16 dirá «hoy»; en «Tu año» (A23) el título sale del año anterior y entra en el
  nuevo; A10/A11 («diez episodios en seis días») se rompen si se repite un episodio.
  No hay forma de decir «la primera vez» ni de contar veces con la base local
  (solo Trakt, A17).
- **«Marcado a mano» no se distingue con certeza.** `Marcar vista` guarda una fila
  con `watchDuration == totalDuration` y `lastWatched = ahora`, y el servicio le
  pone `watchedAt = ahora`: igual que una reproducción real. Única pista: posición
  exactamente igual a la duración (y duración de 1 h justa cuando no se conocía).
  Las condiciones «no sale si se marcó a mano» de A10 y A16 necesitan esa
  heurística o una columna nueva; no hay dato fiable hoy.
- Lo sincronizado desde Trakt o desde otro aparato llega con su `watchedAt` real.
- Filas anteriores al esquema 20: `watchedAt` es NULL aunque estén terminadas; al
  guardarse otra vez heredan `lastWatched`. `isWatched` cubre los dos casos, pero una
  frase con fecha debe exigir `watchedAt != null`.

### 2. ¿Existe algún marcador de adultos además de categorías ocultas/con candado? — **Sí, por nombre.**

Las listas no traen una marca fiable (no se usa ningún campo `is_adult` del proveedor),
pero la app ya reconoce adultos **por el nombre**: `lib/utils/adult_content.dart`
(`isAdultCategory` para categorías y grupos; `isAdultTitle` para títulos que no dejan
duda). Lo usan ya:

- `HomeFilter.adult` (vía `DiscoveryLibrary.adultCategories`): en Inicio, lo de
  adultos se trata como lo de candado; `HomeFilter.isPublic` lo excluye siempre.
- `CastPrivacy` (historial compartido TV↔teléfono), `tv_home_service` (lo que sale
  al lanzador de la TV), Trakt y Descubrir.

`AlmaPrivacy` se apoya en `HomeFilter.isPublic` + `isAdultTitle`, así que una categoría
de adultos **no ocultada por el dueño tampoco sale** en saludos, «Tu año» ni juegos.
Límite honesto: es una heurística de nombres (en 10 idiomas). Una categoría de adultos
con un nombre neutro solo se protege ocultándola o poniéndole candado.

## Cero impacto: reglas y pruebas

Lo que se promete es **cero en arranque, en reposo y en reproducción, medido**. El APK
sí crece (presupuesto abajo). Con un APK por arquitectura instalado a mano no hay
código diferido que valga: el «cero» se consigue por construcción.

| Regla | Quién la vigila |
|---|---|
| Fuera de `lib/alma/` solo se importa `alma.dart` | `test/alma/estructura_test.dart` |
| Lo que lee al arrancar (`lib/design/`) importa solo `alma/arranque.dart`, y esa puerta solo alcanza interruptores, `lib/repositories/prefs/` y textos (ni `home_filter`, ni base, ni servicios) | ídem |
| Un juego (`lib/alma/juegos/<juego>/`) solo lo nombra `lib/alma/sala.dart` (constructor de la ruta) | ídem |
| `sala.dart` solo la importa Ajustes (`lib/screens/settings/`, la fila de la versión); `alma.dart` no la exporta | ídem |
| «Tu año» (`lib/screens/alma/`) y la lectura del historial (`lib/services/alma_recuerdos.dart`) solo se importan desde Ajustes y desde la sala; el reproductor, Inicio y la fachada no los alcanzan ni a través de otra pantalla | ídem |
| Ni el arranque, ni el reproductor (`player_widget.dart`, `lib/widgets/player/`, `lib/playback/`), ni Inicio, ni `alma.dart` alcanzan un juego sin cruzar `sala.dart` | ídem (recorre los imports) |
| `main.dart`, `main_tv.dart` y `service_locator.dart` no nombran «alma» | ídem |
| En `lib/alma/` (fuera de juegos y sala): sin `Timer`, `Ticker`, `AnimationController`, `addListener`, `listen`, `Future.delayed`, `ValueListenableBuilder`/`ListenableBuilder`/`StreamBuilder`/`FutureBuilder`, animaciones implícitas (`Animated…`, `TweenAnimationBuilder`), `WidgetsBindingObserver`, `DateTime.now()` (el reloj se inyecta), `dart:io`, red, `getIt`, `SharedPreferences.getInstance`, recursos | ídem |
| Los widgets de un juego se llaman `Juego…` | ídem (para `expectSinJuegos`) |
| Con el interruptor apagado o la app bloqueada, ningún detalle se monta ni se calcula; y una frase fuera de la compuerta tampoco sale | `test/alma/cero_impacto_test.dart`, `test/alma/alma_test.dart` |
| El arranque no importa `sala.dart` ni ningún juego | `test/alma/estructura_test.dart` |
| Hasta Inicio, sin historial y con historial sembrado, con los interruptores encendidos y apagados: ningún temporizador creado desde `lib/alma`, nadie nuevo creando temporizadores (se compara QUIÉN los crea, por su pila, tras una pasada de calentamiento: el total depende de la carga de la máquina), y los mismos motores de fotogramas, oyentes de `AppLock`/incógnito e imágenes | `test/alma/arranque_test.dart` |
| 0 recursos nuevos (`assets/`, `pubspec.yaml`) | `test/alma/presupuesto_test.dart` |
| Tope de código fuente de `lib/alma` y de textos `alma_*` (alarma temprana) | ídem |

**Todo detalle se pinta dentro de `AlmaDetalle`** (también las horas nuevas, con
`pieza: AlmaPieza.hora`; la de la cabecera de TV que ya existía, no):

```dart
AlmaDetalle(builder: (context) {            // pieza: AlmaPieza.titulo por defecto
  final frase = Alma.of(context).leftOff(h.lastWatched);
  return frase == null ? null : Text(frase);
})
```

Apagado no llama al `builder`. En las pruebas de widgets de cada pieza:

```dart
import '../alma/cero_impacto.dart';
AlmaSwitches.debugSet(AlmaSwitches.off);
await tester.pumpWidget(pantalla);
expectAlmaApagada(tester);   // ningún AlmaVisible, ningún Juego…, ningún motor de fotogramas
```

**Ayudantes de prueba comunes** (`test/alma/`):

- `cero_impacto.dart` → `expectAlmaApagada(tester)`, `expectSinJuegos(tester)`.
- `no_se_corta.dart` → `await expectNoSeCorta(tester, builder: (context) => miTarjeta)`:
  pinta en los 10 idiomas × 12/24 h × letra normal y grande (el árabe, de derecha a
  izquierda) y falla si un texto pasa de sus líneas (`didExceedMaxLines`) o algo se
  desborda. Mide con la tipografía de pruebas (letras cuadradas): pesimista a propósito.

Excepción única a «sin temporizadores»: A2 (hora de fin en pausa), un `Timer` por
minuto, solo en pausa y con el rótulo visible, cancelado al reanudar. Vive en
`lib/widgets/player/controls/`, **no** en `lib/alma/`, y lo revisa el ingeniero de
reproducción.

## Presupuestos

| Qué | Tope | Alarma |
|---|---|---|
| APK QA armeabi-v7a, sobre el del tren en que se integra | **+250 KB** con todo dentro | +200 KB |
| Recursos nuevos | **0 archivos** | — |
| Arranque en frío en la TV | diferencia de medianas **≤ 1 % o ≤ 30 ms** (lo mayor) | — |
| Memoria en reposo (Inicio, 30 s quieto) | ≤ 1 MB de PSS | — |
| Memoria por juego abierto | **≤ 15 MB** de PSS sobre Ajustes justo antes de entrar | 10 MB |
| Resto 10 s después de salir de un juego | **≤ 2 MB** | — |
| Fluidez | juegos por turnos: sin fotogramas > 32 ms; tiempo real: ≥ 95 % en 16,7 ms o modo degradado | — |
| Reproducción | mismos fotogramas perdidos ± ruido en 10 min del mismo archivo | — |

Reparto orientativo del APK: detalles y huevos ≤ 60 KB, cada juego ≤ 50 KB, textos
≤ 40 KB. **Ese reparto no se cumple** (medida de abajo): los textos son 112 KB de
código más sus cadenas. Lo que manda es el tope total de +250 KB.

### Cómo se mide

**Tamaño (servidor, sin TV).** Dos APK **release, armeabi-v7a, del mismo sabor**,
construidos igual: el de la rama y, **obligatorio**, el del tren sobre el que se integra
(la compilación QA de ese tren; no hay cifra fija, la base cambia con cada tren). El
guion rechaza otra ABI, un APK universal y mezclar sabores; falla con un recurso nuevo o
que crece; y dice cuánto es código y cuánto datos, y cuánto falta para bajar un escalón:

```sh
python3 -I tool/perf/alma_tamano.py RAMA.apk BASE.apk
# hoy: BASE = apks/tren0102b/02dbe90d02/rensi-qa-armeabi-v7a.apk (48 772 185 bytes)
flutter build apk --release --target-platform android-arm --analyze-size   # atribuye el aumento a lib/alma
```

**En la TV de 32 bits (2,4 GB).** Con la app QA, una lista ya sembrada y en Inicio
(`tool/perf/perf_tv.py`; no reproduce nada y solo guarda números):

1. **Arranque en frío A/B:** `python3 -I tool/perf/perf_tv.py SERIE comparar base=BASE.apk alma=RAMA.apk 3`
   (alterna A B B A A B; mediana de tres pasadas por APK). Pasa si la diferencia de
   medianas es ≤ 1 % o ≤ 30 ms.
2. **Memoria en reposo:** en Inicio, 30 s sin tocar, `adb -s SERIE shell dumpsys meminfo info.breisner.rensi.iptv.qa`
   → «TOTAL PSS». Tres repeticiones por APK, mediana. Pasa con ≤ 1 MB.
3. **Memoria por juego:** PSS en Ajustes › Ayuda y acerca de justo antes de entrar; tras 60 s
   de partida (≤ +15 MB); 10 s después de salir con Atrás, Atrás (≤ +2 MB). Tres
   repeticiones y mediana.
4. **Fotogramas:** `adb shell dumpsys gfxinfo info.breisner.rensi.iptv.qa reset`, 60 s
   de partida, `dumpsys gfxinfo …` → percentiles y «Janky frames».
5. **Reproducción A/B:** diez minutos del mismo archivo con cada APK; fotogramas
   perdidos iguales ± ruido, y que «termina a las» y la pausa no repinten fuera de
   su rótulo.
6. **Mando:** entrar por la sala de atrás, jugar, Atrás, Atrás; el foco vuelve a la
   fila de la versión.

#### Medida del 2027-01-01 (integración `tren/alma` 3f1a19d3 sobre la tanda B 02dbe90d02)

`libapp.so` crece a escalones de 16 384 bytes por segmento (código y datos se alinean
cada uno por su lado), y el APK lo guarda sin comprimir: lo que crece `libapp.so` es lo
que crece el APK.

| | APK | Código (.text) | Datos (.rodata) |
|---|---|---|---|
| Integración tal cual | **+262 144** (tope 256 000: fuera por 6 144) | +162 736 | +99 304 |
| Con el recorte de abajo | **+229 376** (224,0 KB: dentro; por encima de la alarma de 200) | +141 112 | +96 400 |

Quién se lleva el código (tamaño de cada función, `--print-instructions-sizes-to`):

| Pieza | Código | Qué es |
|---|---|---|
| Textos generados en 10 idiomas (43 claves nuevas) | **112 KB de 163** | cada `select`/`plural` es código en cada idioma |
| · fichas `fic_alma_*` (11 claves) | 46,4 KB | `fic_alma_marked` sola, 11,7 KB |
| · relojes `rep_alma_*` (5) + `rep_ends_at` | 31,7 KB | |
| · cimientos `alma_*` (26; 8 sin usar no pesan) | 27,9 KB | `alma_left_weekday`, 6,7 KB |
| · Inicio `nav_home_hello` | 6,1 KB | |
| Dart de las piezas | ~50 KB | `hechos.dart` 8,2 · `alma.dart` 5,9 · `detail_alma.dart` 3,4 · el resto, repartido en las pantallas |

**El recorte (−32 768 bytes, dos escalones):** un `select`/`plural` que en un idioma solo
tiene la rama `other` dice siempre lo mismo, pero generaba su código igualmente. La forma
de la una (`{hour, select, …}`) solo cambia en español y portugués: en los otros ocho era
peso muerto en cada frase con hora. `tool/l10n_merge.dart` los deja ahora en su texto al
ensamblar (menos en la plantilla inglesa, de la que salen los parámetros); los ARB de
cada flujo no cambian y `tool/l10n_check.dart` sigue exigiendo los mismos marcadores.
Ahorra 21,6 KB de código: 1,5–1,9 KB por cada frase con hora.

**Para no volver a pasarse** (quedan 13,6 KB de código y 12,0 KB de datos hasta el
siguiente escalón, y 26,6 KB hasta el tope):

- Una frase con `select` o `plural` cuesta 2–7 KB entre los 10 idiomas; una sin ellos,
  0,1–1 KB. Antes de añadir una, mira si se puede decir con una que ya existe.
- Una rama que ningún idioma distingue no se escribe. Dos `select` en una frase
  multiplican, no suman.
- Lo que no se llama no pesa (`alma_seen_*` y `alma_eps_left*` hoy pesan 0): no hace
  falta borrar textos sin usar para ganar tamaño, pero tampoco se gana nada con ello.

Las cifras antes/después van en la entrega. **Sin cifras no está hecho.**

### Lo que estas pruebas no cubren (todavía)

- `arranque_test.dart` arranca el armazón de prueba (`HomeShell` + Inicio), no el
  `main` real con sus servicios; y atribuye temporizadores por la pila de quien los
  crea. Cada autor que ponga una pieza en Inicio debe verla pasar con historial.
- «Al salir no queda nada» de cada juego: la escribe el autor de cada juego (la de «A oscuras», en `test/alma/juegos/juego_laberinto_test.dart`).
- Fijar la lista de pasos de `main`: hoy solo se comprueba que el arranque no
  nombra «alma».
- Nada se ha medido aún en la TV: los cimientos no añaden nada que se ejecute al
  arrancar, pero la cifra hay que tomarla con el APK del tren.

## Fichas: la línea junto al botón principal

`lib/alma/hechos.dart` (cálculos puros `AlmaHechos`; la frase, `alma.fichaPelicula` y
`alma.fichaSerie`) y `lib/screens/detail/detail_alma.dart` (la línea, la lectura con el
botón y el reloj de pruebas `debugDetailAlmaNow`). Una sola línea por ficha.

| Ficha | Qué sale |
|---|---|
| Serie | lista vista entera → quedan ≤ 4 de la temporada → a medias: «Lo dejaste… · termina a las…» → «Temporada N terminada» → hora de fin |
| Película | a medias: «Lo dejaste… · termina a las…» · vista: «Marcada como vista hace… · si empiezas ahora, termina a las…» · sin ver: hora de fin |

- **La hora de fin no se tapa** en película ni al reanudar: las frases devuelven una
  lista, de la más completa a la más corta, y `DetailAlmaLine.fit` pinta la primera que
  cabe entera en su ancho y sus líneas (1 en película de TV; 2 en el resto). Si no
  caben las dos cosas, queda la hora. Nunca puntos suspensivos si hay una más corta.
- **Toda la línea, hora de fin incluida, obedece a `alma_detalles`**
  (`Alma.permite(AlmaPieza.hora)`): apagado, la ficha de siempre. Con la app cerrada
  con PIN solo queda la hora (`AlmaPieza.titulo` calla lo demás). «A la 1:05» sale de
  `AlmaEnd.form`, sin regla propia.
- Encendido, reserva su alto haya frase o no. Los interruptores se leen **antes** que
  el historial (`readDetailAlma`) para que el hueco esté desde el primer momento.
- **Sin temporizador.** La hora se calcula al pintar y se refresca cuando el botón
  principal recupera el foco y al volver a la pantalla (dependencia de `ModalRoute`).
- «Para acabar la temporada» y «Temporada N terminada» solo si los episodios de TMDb
  **ya cargados** por la ficha confirman que la lista tiene la temporada entera (la
  ficha solo carga los de la temporada que se mira). Sin eso: «…de esta temporada en
  tu lista», y de «terminada» no se dice nada.
- «Has visto todo lo que tiene tu lista» cuenta los especiales. Nunca «has terminado
  la serie»: no hay dato de cuántas temporadas existen.
- Un episodio repetido (dos versiones del mismo número) cuenta una vez.
- El recorrido de episodios de la serie se guarda (`_facts`) mientras no cambien el
  historial, los episodios ni lo cargado de TMDb; al pintar solo se formatea la hora.

### Límite conocido: no se sabe si algo se vio o se marcó

No hay columna de origen del «visto». La única pista de «Marcar vista» es
posición == duración; al reabrir el título la posición cambia y `watchedAt` se
conserva. La duración simbólica que escribe el gesto (`kUnknownDurationCatalogMs`,
`kUnknownDurationDetail` en `lib/utils/resume_position.dart`) no llega a dar una hora
falsa: el reproductor la sustituye por la real de mpv en su primer guardado y, por si
acaso, sin duración en la ficha un total exactamente simbólico no se usa. Por eso:

- la película no dice «La viste hace…» sino **«Marcada como vista hace…»**, que es
  verdad en los dos casos; y con la pista a la vista no dice nada (solo la hora);
- «Temporada N terminada» se calla si dos o más episodios tienen la pista.

Propuesta (alcance nuevo, no hecho): columna `watchedBy` (reproducción / a mano /
Trakt / otro aparato) en el historial, escrita en `saveWatchHistory`; con ella vuelven
«La viste…» y «diez episodios en seis días» sin riesgo.

## Segunda entrega: «Tu año», sorpresas y «A oscuras» (2027-01-02)

Todo vive detrás de Ajustes y nada se prepara antes de abrirlo. Tres piezas, cada una
con su interruptor.

### «Tu año» — `alma_detalles`

- **Dónde:** Ajustes › Apariencia › Pequeños detalles › «Tu año» (la fila solo existe con
  «Detalles sobre lo que ves» encendido). `lib/screens/alma/tu_anio_screen.dart`.
- **Con PIN en casa, lo pide al entrar** (`abrirTuAnio`; pregunta G3, opción
  recomendada): enseña hábitos de quien ve. Es el diálogo de siempre
  (`showParentalPinDialog`), con su misma gracia: recién dado, no se repite. Sin PIN
  configurado, entra sin más.
- **Mínimo de diez:** con menos de 10 películas y episodios terminados no hay resumen
  (`AlmaAnioDatos.minimo`): «Aún es pronto. Tu resumen aparecerá cuando hayas terminado
  10 películas o episodios».
- **Con el mando:** a la izquierda, los periodos (cada año y, debajo, sus meses con
  algo); al pasar por uno, el resumen de la derecha lo acompaña. DERECHA entra en el
  resumen, que se recorre fila a fila; IZQUIERDA vuelve; ATRÁS sale. Al tacto, los
  periodos son una tira sobre el resumen.
- **Privacidad:** `lib/services/alma_recuerdos.dart` solo deja pasar lo que se puede
  nombrar (`AlmaPrivacy.canMention`: ni oculto, ni con candado, ni adultos, ni sin
  carátula, ni fuera del catálogo, ni canales), con el título limpio del catálogo y,
  para un episodio, el nombre de su serie. App cerrada con PIN o incógnito en marcha →
  lista vacía (también si empiezan mientras se lee). No hay red, no se escribe nada y el
  resultado muere con la pantalla.
- **Sin parar la interfaz:** la base contesta en su propio hilo. El historial se pide
  por páginas de 100 filas (por `rowid`, sin `OFFSET`), solo con las columnas que hacen
  falta y con nombre, categoría y género del catálogo ya unidos en UNA consulta; los
  episodios antiguos sin serie apuntada se resuelven aparte, por trozos. El resumen de
  todos los periodos y las sorpresas se calculan UNA vez al abrir (`AlmaAnioDatos`), en
  otro hilo (`compute`) si hay 400 filas o más; moverse por los periodos solo consulta.
  La prueba con 5.000 filas (`test/services/alma_recuerdos_test.dart`) **demuestra el
  troceado, no la fluidez**: comprueba que el trabajo se parte en páginas, que el resumen
  va a otro hilo y que convertir una página tarda poco en el servidor (mediana 0,65 ms,
  máximo 1,9 ms; falla por encima de 8 ms). No mide el hilo de interfaz real: en la
  prueba la base corre en el mismo hilo y no hay fotogramas. **Los tirones se miden en
  la TV.**
- **Coste en reposo:** cero. Sin temporizadores, animaciones propias ni imágenes; las
  barras son un `CustomPainter` quieto.

#### Qué sabe el historial, y qué cifra sostiene

`watch_histories` guarda **una fila por película y una por episodio** (clave: lista e
id), con `last_watched` (la última vez que se puso; se mueve cada vez), `watch_duration`
(la posición alcanzada), `total_duration` y `watched_at` (cuándo se terminó; se mueve si
se termina otra vez). **No hay tabla de sesiones ni de eventos.** Lo marcado visto a mano
se reconoce solo por una heurística (posición = duración) y se deja fuera.

| Cifra | Datos que la sostienen | Veredicto |
|---|---|---|
| Películas / episodios / series terminados en el periodo | filas con `watched_at` en el periodo. Las terminadas anteriores al esquema 20 (sin `watched_at`) NO entran: su `last_watched` puede ser de otro día | **Aproximada, sesgo pequeño y dicho junto a las cifras**: terminar algo otra vez lo cambia de fecha; borrar historial lo quita |
| «Lo que duran, sumado» | suma de `total_duration` de esas filas (sin duración conocida no suman; tope 8 h por fila) | **Cierta** como lo que dice el rótulo; NO es tiempo de visionado y no se presenta como tal |
| Series con más episodios terminados | una fila por episodio → recuento por serie | **Cierta** (mismo matiz de fecha) |
| Géneros | títulos terminados por género del catálogo (una serie, una vez) | **Cierta** |
| Lo último que terminaste | la fila con `watched_at` más reciente del periodo | **Cierta** |
| Más episodios de una serie terminados en un día | episodios (una fila cada uno) con `watched_at` el mismo día; 3 o más | **Cierta como mínimo**: repetir un episodio otro día solo puede restar |
| Doce meses en barras y «el mes en que más terminaste» | películas y episodios terminados por mes (no minutos); las barras lo dicen al lado | **Aproximada, sesgo pequeño** (el de la fecha) |
| Sorpresa: «Lo más antiguo de tu historial» | la fila con `last_watched` más antiguo | **Cierta** con ese rótulo (antes decía «tu primer recuerdo»: no se puede saber) |
| Sorpresa: «Ya hay más de N títulos en tu historial» | recuento de títulos distintos, estrictamente mayor que N | **Cierta**; ya no señala «tu título n.º N» (el orden real no se guarda) |
| Sorpresa: «La sesión de búhos más reciente de tu historial» | la fila más reciente con `last_watched` entre 2:00 y 4:59 | **Cierta** con ese rótulo (no dice que sea la última de verdad: una posterior pudo moverse de fecha) |
| Ficha: aniversario «Tal día como hoy de AAAA la terminaste» | `watched_at` de ese título | **Cierta**; ya no dice «estaba en tu pantalla» (pudo ser en otro aparato) |
| Ficha: «Sesión de búhos» | la hora actual | **Cierta** (no usa el historial) |

**«Tu historial», no «este aparato».** La sincronía trae filas vistas en otros aparatos
(`sync_collections.dart`) y no se pueden separar: `HistoryOrigin` solo recuerda las
últimas 200 llegadas y solo mientras la fila siga como llegó. Por eso ningún texto dice
«visto en este aparato» ni «en tu pantalla»: hablan de «tu historial», y lo único que se
afirma del aparato es que el cálculo se hace en él y nada sale.

**Quitado por inventado o engañoso:** racha de días seguidos y «días con algo» (una fila
por título no registra días); «lo más visto» por tiempo (para una película era su
duración: ganaba la más larga); «tiempo en pantalla» (la posición alcanzada no es tiempo
visto); «lo primero del periodo»; «tu título n.º 100» señalando un título; «hoy cumple
años tu primer recuerdo».

**Para tener rachas y tiempo real haría falta registrar sesiones desde ahora** (no está
hecho; es decisión del dueño): una tabla `watch_days(día, lista, tipo, id, segundos)`,
una fila por título y día, escrita donde ya se guarda el avance. Coste estimado: ~10–15 KB
de APK, una migración de esquema, ~60 bytes por título y día en disco (unos 100 KB al año
con uso intenso) sin escrituras nuevas (va en la misma transacción que el avance), y
privacidad: no se escribe en incógnito, se borra con el historial, no sale del aparato, y
habría que decidir si viaja en la copia. Solo contaría desde el día en que se active.

**Del diseño de producto (A23) que no está hecho:** la tarjeta de Inicio de
diciembre–enero (tocaría Inicio); «la serie vista en menos días» y «la más larga»; y
está en Ajustes, no «dentro de Historial» (decisión del dueño, abajo).

### Sorpresas — `alma_huevos`

Nunca una ventana, un aviso ni nada que tome el foco: son frases dentro de una línea o
una fila que ya existía (`lib/alma/sorpresas.dart`, puro; el reloj llega de `Alma`).

| Sorpresa | Dónde | Cuándo sale | Cuándo NO |
|---|---|---|---|
| Aniversario: «Tal día como hoy de 2025 la terminaste · si empiezas ahora, termina a las 23:10» | línea de la ficha de película | el día y mes en que quedó vista, un año o más después | marcada a mano; otro día; 29-F en año no bisiesto |
| Sesión de búhos: «Sesión de búhos · si empiezas ahora, termina a las 4:45» | línea de la ficha de película sin ver | de 2:00 a 4:59 | sin duración de fiar; si acabaría «mañana» |
| Lo más antiguo de tu historial | grupo «Sorpresas» de «Tu año» | siempre que haya historial | — |
| Ya hay más de 100 (250, 500, 1000…) títulos en tu historial | ídem | con 101 o más; cuenta títulos distintos (una serie, una vez) | — |
| La sesión de búhos más reciente de tu historial | ídem | si algo se puso de 2:00 a 4:59 | — |

- La hora de fin no se tapa: la sorpresa va delante y la frase de siempre queda detrás
  en la lista (`DetailAlmaLine.fit` pinta la primera que cabe).
- En la ficha hace falta además `alma_detalles` (es su línea); con la app cerrada con
  PIN no hay sorpresas y la hora sigue.
- **No hay sorpresas en Inicio, a propósito:** exigirían leer el historial entero al
  cargar Inicio.

### La sala de atrás y «A oscuras» (nombre provisional) — `alma_juegos`

- **Cómo se llega:** Ajustes › Ayuda y acerca de › «Versión de la app»: OK cinco veces
  seguidas (a la tercera, «Al fondo hay una puerta»). La ayuda del interruptor da la
  pista: «la versión de la app guarda un secreto». Sin temporizador: la cuenta vuelve a
  cero cuando la fila pierde el foco. Apagado (o con la app cerrada con PIN), la fila es
  la de siempre y OK no hace nada. Para el lector de pantalla es un dato con su valor,
  no un botón. `lib/screens/settings/version_entry.dart`.
- **Cuándo NO se abre** (`salaDisponible`, `lib/alma/sala.dart`): con algo
  reproduciéndose (`PlayerState.isPlayerActive`, también en ventana flotante), con la TV
  recibiendo un envío (`CastEvents.sessionActive`) o con el teléfono enviando
  (`CastSenderController.isCasting`). Entonces OK sobre la versión no cuenta ni da pista.
- **PIN:** el juego escribe títulos del historial, así que con PIN en casa lo pide al
  abrir (mismo diálogo y gracia). Quien no lo da juega igual, con las palabras propias
  del juego. Con «Detalles sobre lo que ves» apagado no hay títulos y no se pide.
- **Nombre:** «A oscuras» es provisional (lo elige el dueño; alternativas propuestas:
  «Entradas, por favor», «Luces fuera», «Última fila»). En el código es `laberinto`.
  **«El Acomodador» queda reservado** para el diseño por turnos (C2), que no es este.
- **El juego** (`lib/alma/juegos/laberinto/`): vas con una linterna por una sala de
  cine a oscuras y recorres los pasillos recogiendo las entradas de la sesión
  (cada una lleva una letra del título que se proyecta: uno de tu historial; cada
  sesión, otro). Cada entrada vale la **cadencia** (×1 a ×5), que sube cada 12 entradas
  seguidas sin que te alcancen. Los **Destripes** (bocadillos de diálogo con patas, de
  los que cuentan el final) no están al empezar: entran de uno en uno, en un punto al
  azar lejos de ti, y se anuncian 1,2 s antes de moverse; cada sesión admite más (2 a 5),
  entran antes (cada 7 s a 2,8 s) y corren más (siempre menos que tú). Si uno te
  alcanza, la linterna pierde una pila (tres) y tú la cadencia, y la sala se despeja; tú
  sigues donde estabas. OK grita «¡silencio!» (hasta tres; hay dos por sesión) y los
  deja quietos 4 s. Con todas las entradas, la sala queda lista (+25 × sesión; sin
  un solo destripe, +60 y **recuperas una pila**). Sin pilas, se acabó.
- **Mando:** cruceta = moverse (la orden se recuerda hasta el cruce; dar la vuelta es
  inmediato); OK = «¡silencio!»; ATRÁS jugando = pausa; ATRÁS en pausa, en la portada o
  al acabar = salir, y el foco vuelve a la fila de la versión. Al tacto: deslizar, tocar
  y un botón de pausa.
- **Original por construcción:** sala generada con semilla en cada sesión (sin
  callejones), nombre, reglas, puntuación y figuras propios, colores del tema. Sin
  imágenes, sin sonido, sin red. Las letras van por grafemas (`characters`): en hindi o
  árabe una letra con sus marcas es una sola entrada.
- **Privacidad:** los títulos son texto (`titulosDeLaSala`: de las últimas 200 filas del
  historial, lo que pasa `AlmaPrivacy`). Con «Detalles sobre lo que ves» apagado
  (`AlmaPieza.titulo`) no se lee el historial y el juego usa palabras propias
  (`Motor.neutros`).
- **Puntuación local:** `alma_laberinto_record` (`PrefScope.device`: no viaja en la
  copia ni se sincroniza).
- **Coste:** el motor de fotogramas solo corre jugando; en la portada, en pausa y al
  acabar está parado. Tres capas con `RepaintBoundary`: pasillos (una vez por sesión),
  entradas (al recoger una; letras medidas una vez) y actores (cada fotograma). Las
  reglas (`motor.dart`) son Dart puro con paso fijo de 1/60 s: la misma semilla y las
  mismas órdenes dan la misma partida.
- **Sin biblioteca diferida, a propósito:** el APK se instala entero, uno por
  arquitectura; un `import … deferred` acabaría en el mismo `libapp.so`.

#### No es «El Acomodador» del diseño de producto (C2)

Comparte género (laberinto y persecución) y decorado (sala de cine a oscuras, linterna,
entradas, Destripes como bocadillos con patas, sala generada en cada partida), pero no
es aquel juego, y por eso no lleva su nombre:

| Diseño C2 («El Acomodador») | Lo construido («A oscuras») |
|---|---|
| **Por turnos**: los Destripes solo se mueven cuando te mueves | **Tiempo real** (60 fotogramas por segundo, paso fijo) |
| Entradas = tus películas, a recoger **en el orden en que las viste** | Entradas = las letras de UN título; se recogen todas, en cualquier orden |
| Solo se ve lo que ilumina la linterna | Toda la sala a la vista; la linterna es dibujo |
| Un poder por sala según el género más visto (cuatro) | Un solo poder: «¡silencio!» |
| Tres tipos de Destripe | Uno, con distinta puntería |
| Platea (bloques de butacas, pasillos, puertas) | Laberinto trenzado sin callejones |
| Sesiones matinal / tarde / noche / golfa | Sesiones numeradas, con su curva |
| Carátulas del fondo seguro | Solo texto (ni una imagen) |

El diseño por turnos es mejor para el mando de la TV (no exige reflejos ni fotogramas);
«en el orden en que las viste» tropieza con lo mismo que «Tu año»: el historial solo
guarda la última vez. Hacer el C2 de verdad es reescribir reglas y pruebas (~8–10 h
aprovechando la sala, el panel y el arnés).

#### Diferencias con el diseño que quedan para decisión del dueño

- **Modo tranquilo** (sin prisa) y «luces encendidas»: el diseño los pide en los tres
  juegos; este, en tiempo real, no los tiene. El lector de pantalla oye el marcador y
  los avisos, no cada jugada.
- **Entrada visible tras descubrir la sala** (G1): no hay; se entra siempre con los
  cinco OK.
- **Récord en la copia:** el diseño dice que viaja; aquí es solo del aparato
  (`PrefScope.device`).
- **«Tu año» en Historial o en Ajustes:** el diseño lo ponía dentro de Historial; está
  en Ajustes › Apariencia › Pequeños detalles, junto a su interruptor.
- **«Destripe»** es el nombre del diseño; en español de América se dice «spoiler». Si
  se quiere neutro, son cinco textos en español.
- Registrar sesiones para tener rachas y tiempo reales (arriba), y «Orden de emisión»
  (abajo, con su coste).

### Pruebas de la segunda entrega

| Qué | Dónde |
|---|---|
| Cálculo de «Tu año» (solo lo terminado, en su fecha) y de las sorpresas, con reloj inyectado | `test/alma/anio_test.dart`, `test/alma/sorpresas_test.dart` |
| Lectura del historial: privacidad, M3U, fecha de fin, 5.000 filas por páginas, otro hilo, títulos del juego con los detalles apagados | `test/services/alma_recuerdos_test.dart` |
| Pantalla: foco con mando, una sola carga, PIN, mínimo de diez, apagado, bloqueo, vacío, 10 idiomas × TV/móvil × letra | `test/screens/alma/tu_anio_screen_test.dart` |
| Reglas del juego: salas (200 semillas), movimiento, cadencia, aparición de los Destripes, «¡silencio!», pilas, sesiones, grafemas, determinismo | `test/alma/juegos/motor_test.dart` |
| Juego: mando, pausa, salida, marca local, parado no pinta, al salir no queda nada, 10 idiomas | `test/alma/juegos/juego_laberinto_test.dart` |
| La puerta: cinco OK, pista, foco de vuelta, semántica, no se abre con reproducción o envío, PIN antes de los títulos, apagado sin temporizadores, app cerrada, sin títulos con los detalles apagados | `test/alma/sala_test.dart`, `test/screens/settings/settings_alma_test.dart` |
| Nadie alcanza la sala, el juego ni «Tu año» si no es por Ajustes | `test/alma/estructura_test.dart` |

### Medida del 2027-01-02 (rama `feat/alma-2` sobre el tren 0104, `332b08d5de`)

APK QA armeabi-v7a; base 51 787 165 bytes (`apks/tren0104/332b08d5de`).
`python3 -I tool/perf/alma_tamano.py RAMA BASE`.

| Commit | Qué | APK | Sobre la base |
|---|---|---|---|
| `382a6668` | «Tu año» (primera versión) | 51 869 085 | +81 920 |
| `38d30aee` | + sorpresas | 51 885 469 | +98 304 |
| `054de80a` | + la sala y el juego | 52 000 157 | +212 992 |
| `2db4b9cd` | primera entrega de esta rama | 51 983 773 | +196 608 |
| `dfa67f8e` | correcciones (lectura por páginas, «Tu año» solo con lo cierto, «El Acomodador») | 52 000 157 | +212 992 |
| `3df1c5e8` | cuatro textos menos y dos más cortos | 51 983 773 | +196 608 |
| `832c7188` | PIN, mínimo de diez, sala que no se cruza con lo que suena, cifras corregidas | **51 983 773** | **+196 608 (192,0 KB)** |

Dentro del tope (+250 KB) y por debajo de la alarma (+200 KB). `libapp.so` crece a
escalones de 16 384 por segmento: código +118 528 (a 3 432 del escalón de arriba); datos
+82 840 (a **1 302** del de arriba: un par de textos nuevos en diez idiomas lo suben a
+212 992, que sigue dentro del tope pero pasa la alarma).

Reparto por función medido en `497fdedd` (`--print-instructions-sizes-to`, solo código;
después ha cambiado poco): el juego ~55 KB, «Tu año» (cálculo, lectura y pantalla)
~38 KB, textos en 10 idiomas ~7 KB de código más ~14 KB de cadenas, sorpresas ~2 KB, la
sala y la fila de la versión ~2 KB. Cada KB de código Dart cuesta ~1,6 KB de APK (mapas
de pila, descriptores y constantes que lo acompañan). Cada clave de texto cuesta en
torno a 1 KB entre sus diez idiomas: por eso se quitaron las prescindibles.

**Qué costaría «Orden de emisión»** (no empezado; estimación con lo medido): reglas y
pantalla de un juego de este tamaño son ~55 KB de código ≈ 90 KB de APK, más ~20 claves
de texto ≈ 20 KB: **+100 a +120 KB**, es decir, la rama quedaría en torno a +300–315 KB
sobre la base, por encima del tope actual de +250 KB. Trabajo: el diseño de producto lo
cifra en 18 h; reutilizando el panel, el marcador, el arnés de pruebas y la sala, 2 o 3
días de autor con sus pruebas y los diez idiomas.

### Lo que no está verificado sin TV

- Fotogramas reales de «A oscuras» en la TV de 32 bits (`dumpsys gfxinfo`, 60 s de
  partida): por construcción pinta muy poco, pero no hay cifra.
- Memoria al abrir y al cerrar el juego y «Tu año» (PSS antes, durante y 10 s después).
- Arranque en frío A/B y memoria en reposo con este APK (no se añadió nada al arranque
  ni a Inicio: lo vigila `estructura_test.dart`, pero la cifra hay que tomarla).
- «Tu año» con miles de filas en la TV: los tramos en el hilo de interfaz están medidos
  en el servidor (máximo 1,9 ms con páginas de 100 filas), no en la TV; tampoco lo que
  tarda en arrancar el otro hilo del cálculo.
- El aspecto de las figuras nuevas (linterna, Destripes) en pantalla real: solo se han
  visto en capturas de prueba.
