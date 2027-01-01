# Detalles con alma — guía de desarrollo

Diseño aprobado: «Detalles con alma» (propuesta del equipo de producto, 2027-01-01).
Este documento es lo que necesita quien programe una pieza: la puerta única, las
reglas que no se negocian, lo que se leyó en el código y los presupuestos.

## La puerta única: `lib/alma/alma.dart`

Desde fuera de `lib/alma/` **solo** se importa `package:rensi_iptv/alma/alma.dart`.
No tiene widgets, temporizadores, oyentes ni E/S: funciones puras que devuelven una
frase o `null` («mejor un hueco que una frase falsa»).

```dart
final alma = Alma.of(context);            // idioma y formato 12/24 h del aparato
alma.endsAt(restante, speed: 1.25);       // «Termina a las 23:47» · «Termina mañana a las 0:12» · null
alma.end(restante, speed: v);             // AlmaEnd(at, time, tomorrow) para frases propias
alma.duration(d);                         // «1 h 34 min» · «2 h» · «38 min» · null
alma.episodesLeft(n, total: suma);        // «Te quedan 2 episodios · 1 h 34 min» · null si n ≤ 0
alma.leftOff(h.lastWatched);              // «Lo dejaste el martes por la noche» · null con < 12 h
alma.seenAgo(h.watchedAt!);               // «La viste hace un año» (solo películas)
alma.ago(fecha);                          // AlmaAgo(unit, n, days): para frases propias
alma.hora(t); alma.now();                 // hora formateada; reloj
```

- **Reloj inyectable:** `Alma(loc: …, hora: …, now: () => fijo)`, `Alma.of(context, now: …)`
  o `withClock(Clock.fixed(…), …)` del paquete `clock` (es el reloj por defecto).
- **Frases nuevas:** cada autor añade las suyas en el ARB de su flujo y un método en su
  archivo de `lib/alma/` (`reloj.dart`, `hechos.dart`…), reexportado desde `alma.dart`.
  Nunca se pegan trozos: un mensaje ICU entero por frase (`select`/`plural`).
- **Prefijo de textos:** `alma_` es de los cimientos (`lib/l10n/src/alma/`). Relojes del
  reproductor: `rep_`; fichas: `fic_`; Inicio: `nav_`/`dsc_`, como hasta ahora.

### Interruptores: `AlmaSwitches`

Tres `PrefKey<bool>` (`lib/repositories/prefs/alma_prefs.dart`), visibles en
Ajustes › Apariencia, grupo «Detalles con alma», y que viajan en la copia:
`alma_detalles`, `alma_huevos`, `alma_juegos`.

```dart
final s = await AlmaSwitches.read();   // en la carga que la pantalla YA hace
if (s.detalles) …                       // s.sorpresas, s.juegos
AlmaSwitches.now                        // lo último leído; todo apagado hasta la 1.ª lectura
```

- No se lee nada al arrancar. `read()` son tres consultas al mapa de preferencias que
  ya está en memoria.
- Cambiarlos en Ajustes refresca `AlmaSwitches.now`. Tras restaurar una copia, el
  siguiente `read()` trae lo restaurado.
- **Los relojes («termina a las…», A1–A7) no miran ningún interruptor.**

### Privacidad: `AlmaPrivacy` (el «fondo seguro»)

Una sola regla decide si un título se puede **nombrar** (o enseñar su carátula) fuera
de su sitio habitual: saludo de Inicio, «Tu año», entradas, juegos.

```dart
final p = AlmaPrivacy(homeFilter, live: liveRules);   // foto; sin E/S
p.silent                                   // app bloqueada o incógnito en marcha: nada con título
p.canMention(playlistId: …, type: …, categoryId: …, title: …, hasCover: …)
p.canMentionItem(playlistId, contentItem)  // también canales (necesita `live`)
p.mentionable(playlistId, filas, await homeFilter.categoriesOf(playlistId, filas))
```

No inventa criterio; aplica los que ya existían:

| Caso | Se nombra | Regla reutilizada |
|---|---|---|
| Categoría oculta, con candado o de adultos (con o sin PIN dado) | no | `HomeFilter.isPublic` |
| Título que por sí solo es de adultos | no | `isAdultTitle` (`lib/utils/adult_content.dart`) |
| Canal oculto o con candado | no | `LiveRules.isHidden` / `isLocked` (los conjuntos de `LiveRules.publishable`) |
| Categoría desconocida (la fila ya no está en el catálogo) | no | como `CastPrivacy.shareable` |
| Sin título o sin carátula propios | no | diseño, sección E |
| App cerrada con PIN (`AppLock.locked`) | nada | se mira en cada consulta, sin oyentes |
| Sesión en incógnito en marcha (`PlayerState.incognito`) | nada | ídem; además el incógnito no escribe historial |

Los detalles **dentro de la ficha del propio título** (A15, A16…) no pasan por aquí:
a la ficha ya se llegó pasando el candado. En Inicio, si el título no pasa, la frase
va sin título o no sale.

`HomeFilter.categoriesOf` es **una** consulta (la misma que ya hace
`HomeFilter.watched`). Inicio ya tiene su `HomeFilter`: no se carga otro.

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
