# Compañero web en el móvil

**Propuesta de partida** de producto y arquitectura, sin código todavía. No es
el diseño final: lo revisa el equipo de producto. Base: `prueba/rc8`
(`bf07050f`).

La TV sirve una página en la red de casa. Se entra escaneando un QR que enseña
la TV; en el móvil no se instala nada. Desde ahí se maneja la TV, se escribe con
el teclado del teléfono y se busca qué ver.

Estado de lo relacionado al escribir esto:

- **Enviar entre aparatos** (`feat/enviar-tv-a-tv`) y **asistente**
  (`feat/asistente`) no están subidas: son ramas locales sobre `rc8` con trabajo
  sin confirmar. La primera está avanzada (relevo por referencia, ~2.000 líneas
  y tests); la segunda solo tiene el cliente del servicio de IA y su
  configuración, **sin herramientas todavía**. Eso es una ventaja: la capa de
  acciones de §3.4 se puede acordar antes de que el asistente escriba la suya.
- Lo que cito de esas ramas va por nombre de archivo, no por línea.

## Tres hechos que condicionan el diseño

1. **El navegador del móvil no acepta el certificado propio de la TV.** El canal
   de envío actual va por `wss://` con certificado fijado
   (`lib/services/cast/cast_receiver_server.dart:499-508`), que una app puede
   fijar y un navegador no: saldría el aviso de «sitio no seguro». La web va por
   **HTTP plano en la red local**, como ya van hoy las páginas de configurar
   desde el teléfono (`lib/screens/onboarding/local_setup_server.dart:184`).
2. **Una página HTTP no tiene «contexto seguro».** En el móvil eso quita:
   micrófono (`getUserMedia`), leer el portapapeles por programa, mantener la
   pantalla encendida, instalación como app y `crypto.subtle`. Consecuencias:
   «hablarle al asistente» se hace con el **dictado del teclado del teléfono**
   sobre un campo de texto (no cuesta nada); pegar es el gesto normal de pegar;
   y el emparejamiento no puede usar el cifrado del protocolo de envío.
3. **Casi todo lo difícil ya existe.** Inyectar teclas y texto
   (`lib/widgets/cast/cast_remote_input.dart:30`), el puerto de reproducción
   (`lib/services/cast/cast_playback_port.dart:67`), ejecutar acciones sin tecla
   (`lib/input/remote_actions.dart:50`), la búsqueda local que ya respeta el
   control parental (`lib/repositories/search_repository.dart:429-442`), el
   filtro de red local y de DNS rebinding (`lib/security/lan_guard.dart:8-39`),
   el freno de intentos (`cast_receiver_server.dart:1006`) y abrir un título por
   referencia sin que viaje ninguna dirección (`cast_handoff.dart`, rama de
   enviar). Falta la base común, la web y el emparejamiento para navegador.

## 1. Ideas, por valor / coste

Para quien ve sobre todo cine y series con dos TV y un teléfono. Horas de
programar y probar sin TV; la validación en casa va aparte (§5).

| # | Idea | Qué gana | En el móvil | Horas | Riesgo |
|---|------|----------|-------------|-------|--------|
| 1 | **Mando y teclado** | Escribir en la TV con el teclado del teléfono y no depender del mando. | Cruceta grande abajo, OK, atrás, inicio, menú. Si la TV tiene un campo de texto con foco, aparece arriba un campo espejo que escribe en vivo. | 5–6 | Bajo: ya existe para el emisor nativo. |
| 2 | **Buscar y «Ver en la TV»** | Buscar cómodo en el móvil y que la película empiece en la TV. | Campo de búsqueda, resultados con carátula, año y «visto». Cada uno: «Ver en la TV» y «Abrir ficha en la TV». | 7–8 | Medio: carátulas a través de la TV y que no se escape ninguna dirección del proveedor. |
| 3 | **Ahora suena** | Pausar, saltar y pasar de episodio sin buscar el mando. | Barra fija sobre las pestañas: título, barra de tiempo arrastrable, ±10 s, pausa, siguiente episodio. | 4–5 | Medio: observar el reproductor local (§3.4). |
| 4 | **Seguir viendo** | Retomar la serie con un toque al sentarse. | Primera pantalla: fila de lo empezado con su avance; tocar = reanudar en la TV. | 2–3 | Bajo (reutiliza 2). |
| 5 | **Audio, subtítulos y velocidad** | Cambiar pista sin tapar la película con menús. | Hoja desde «Ahora suena»: listas de audio y subtítulos, velocidad, retraso de subtítulos, temporizador de apagado. | 4–5 | Bajo: el puerto ya lo ofrece. |
| 6 | **Pegar en la TV** | Meter la clave del asistente, la lista, o el código de Trakt/Drive sin teclear con el mando. | «Pegar en la TV»: un cuadro de texto y destino (campo con foco · clave del asistente · lista nueva). | 4–6 | Medio: viaja en claro por la wifi de casa, como ya hace hoy el formulario de la lista. |
| 7 | **Ver después** | Apuntar películas desde el sofá o la cocina sin interrumpir a quien ve la TV. | Botón «+ Ver después» en cada resultado; pestaña con la cola, ordenar y «Ver ahora». | 4–6 | Bajo. Se apoya en Mi lista; no crea otra lista. |
| 8 | **Ficha y catálogo en el móvil** | Elegir con calma (sinopsis, reparto, temporadas) y lanzar un episodio concreto. | Ficha con sinopsis, reparto y temporadas plegables; catálogo por categorías con carga al bajar. | 12–16 | Medio: es la más grande y hay que limitar lo que pide a la TV. |
| 9 | **Segunda pantalla** | Saber quién es ese actor sin pausar ni tapar la imagen. | Bajo «Ahora suena»: reparto del título en curso y sinopsis; tocar a alguien = sus otras películas de tu catálogo. | 4–6 | Bajo (datos de TMDb que ya usa el panel de pausa). |
| 10 | **Asistente desde el móvil** | Pedir «algo corto de ciencia ficción que no haya visto» escribiendo o dictando. | Conversación; las propuestas llegan como tarjetas con «Ver en la TV». | 8–10 | Medio: depende de que `feat/asistente` termine; sin micrófono web (hecho 2). |
| 11 | **Elegir TV y mover entre las dos** | Seguir en el dormitorio lo que se veía en el salón, desde el teléfono. | Selector de TV arriba; «Pasar a la otra TV» en «Ahora suena». | 8–12 | Medio: depende de `feat/enviar-tv-a-tv`; emparejar el móvil con las dos. |
| 12 | **Enviar un enlace o un subtítulo** | Poner en la TV un vídeo por su dirección, o un `.srt` para lo que suena. | «Enviar a la TV»: pegar dirección o elegir archivo. | 6–8 | Medio-alto: hace que la TV abra una dirección arbitraria; solo dueño y solo `http(s)`. |
| 13 | **Noche de cine** | Con visitas, cada uno propone y se vota. | QR de invitado; proponer desde la búsqueda, votar; la TV enseña el ganador. | 12–16 | Alto en relación a su uso real. |
| 14 | **Guía y canales** | Cambiar de canal y ver qué echan. | Lista de canales con el programa actual. | 8–10 | Bajo, pero poco valor para este usuario. |

Descartadas: **audio de la TV en los auriculares del móvil** (transmitir y
sincronizar audio es otro proyecto), **encender la TV desde la página** (un
navegador no puede mandar el paquete de encendido) y **micrófono en la web**
(hecho 2; el dictado del teclado lo cubre).

## 2. Entregas

### Primera entrega: «mando, teclado, buscar y lanzar» (ideas 1–4, ~2 días)

Unas 20–22 h: base común y emparejamiento 6, mando y teclado 5, ahora suena 4,
buscar con carátulas 7, seguir viendo 2. Es lo que el dueño pidió con sus
palabras (mando, eventos desde el móvil, buscar en el móvil y enviarlo a la TV).

**Orden de integración:** primero entra `feat/enviar-tv-a-tv`, porque abrir por
referencia sale de ahí. Si se retrasa, la resolución de la referencia se extrae
a la capa de §3.4 desde esta rama y el relevo pasa a usarla.

Pantallas en el móvil (una sola página, tres pestañas abajo):

1. **Emparejar.** Solo si no hay sesión: «Conectando con *Salón*…», o campo para
   el código de 6 cifras si se entró escribiendo la dirección.
2. **Inicio.** Fila «Seguir viendo» (hasta 12) y accesos: Películas, Series,
   Buscar en la TV.
3. **Buscar.** Campo, filtro Todo · Películas · Series, resultados. Botón «⋯»:
   «Abrir ficha en la TV».
4. **Mando.** Cruceta, OK, atrás, inicio, menú; campo espejo cuando toca.
5. **Barra «Ahora suena»**, fija sobre las pestañas en las tres; al tocarla se
   despliega con la barra de tiempo grande.
6. **Estados de pantalla completa:** TV bloqueada, sin conexión (reintenta
   sola), sesión retirada (volver a escanear).

En la TV: **Ajustes › Compartir › Compañero en el móvil** con el QR, la
dirección escrita, el código, la lista de aparatos con «Olvidar» y el
interruptor. Mientras haya un móvil conectado, un punto discreto en el raíl.

### Segunda entrega: «sin menús en la pantalla» (ideas 5–7, ~2 días)

Unas 14–17 h. Pantallas nuevas: hoja de **pistas y velocidad**, **Pegar en la
TV**, pestaña **Ver después**. Y la fontanería: las páginas sueltas de hoy
(lista, copia, Trakt, Drive, informe) pasan a montarse en la base común (§3.2).

La 8 (ficha y catálogo) es la tercera: es la más grande y conviene decidirla
después de usar la primera en casa.

### Contrato de la API local

Dos puertos en la misma base (§3.2). La web usa solo el de HTTP plano, fijo en
**48656** (si está ocupado, uno libre; el QR lleva el real).

**HTTP**

| Ruta | Qué |
|------|-----|
| `GET /` | La página. Sin sesión enseña «Emparejar». |
| `GET /a/<huella>/app.js`, `app.css` | Recursos empaquetados, cacheables para siempre. |
| `GET /i18n.json?l=<idioma>` | Textos, sacados de las traducciones de la app. |
| `POST /api/pair` | `{"p": "<ficha del QR>"}` o `{"code": "123456"}`. 204 y cookie de sesión; 401 si no vale; 429 con espera. |
| `POST /api/logout` | Cierra esta sesión. |
| `GET /img/<ref>` | Carátula. Solo con sesión. Nunca redirige al proveedor: la TV la trae y la pasa. |
| `GET /api/ws` | Sube a WebSocket. Exige cookie y `Origin` propio. |
| `/x/<ruta al azar>/…` | (2.ª entrega) Las páginas de un solo uso de hoy, con su propio código. |

**Tiempo real: WebSocket, no SSE.** El mando necesita ida y vuelta con poca
espera, `dart:io` ya lo trae y ya hay límites de tamaño para él
(`lib/services/cast/cast_socket_guard.dart`). Con SSE cada tecla sería una
petición nueva y la conexión de eventos ocuparía una de las seis del navegador.

Mensajes JSON de texto, 4 KB máximo hacia la TV:

```
→ {"i": 7, "m": "search", "a": {"q": "dune", "type": "all", "offset": 0}}
← {"i": 7, "ok": true, "r": {"items": [...], "more": true}}
← {"i": 8, "ok": false, "e": "parental"}
← {"ev": "player", "d": {...}}
```

| Método | Argumentos | Entrega |
|--------|-----------|---------|
| `hello` | `{lang}` → nombre de la TV, versión, papel, capacidades y foto del estado | 1 |
| `key` | `{k}`: `up down left right ok back home menu playpause` | 1 |
| `text.set` / `text.submit` | `{t}` (2.000 caracteres máx.) | 1 |
| `player.cmd` | `{c}`: `toggle seek skip next prev stop`, con `ms` | 1 |
| `search` | `{q, type, offset}` → 30 por página | 1 |
| `continue.list` | → hasta 12 | 1 |
| `item.open` | `{ref, play, resume}` | 1 |
| `tracks.get` / `tracks.set` | `{audio}` o `{sub}` | 2 |
| `player.set` | `{rate}`, `{subDelayMs}`, `{sleepMin}` | 2 |
| `later.list` / `later.add` / `later.remove` / `later.move` | `{ref}` | 2 |
| `paste` | `{target, value}`: `focused`, `assistant_key`, `playlist` | 2 |
| `devices.list` / `devices.forget` | solo dueño | 2 |

Un **elemento** es siempre lo mismo: `{ref, kind, title, year, img, progress,
seen, locked}`. `ref` es la referencia del relevo (`HandoffRef`: tipo, id del
catálogo, serie, temporada, episodio y huella de la lista). En una lista M3U,
donde el id es la propia dirección, `ref` es un número que solo vale en esta
sesión y que la TV traduce.

| Evento | Cuándo | Contenido |
|--------|--------|-----------|
| `state` | cambia la pantalla o el foco | `ctx`: `nav player text locked busy`; si hay campo: `{hint, value, secret}` (sin `value` si es secreto) |
| `player` | al cambiar, y como mucho 1 vez/s para la posición | `{item, posMs, durMs, playing, buffering, rate, hasNext}` o `null` |
| `tracks` | cambian las pistas | audio y subtítulos con el elegido |
| `notice` | resultado que merece aviso | `{code}` |
| `bye` | la TV cierra | `revoked`, `replaced`, `closing` |

**Estados del móvil:** `sin sesión → emparejando → conectando → listo`, y desde
`listo`: `tv_bloqueada` (bloqueo de la app en la TV), `ocupada` (la TV pregunta
algo que se contesta delante de ella), `reconectando` (0,5 s → 8 s, y al volver
la página al frente) y `retirada` (vuelve a «Emparejar»).

**Errores (`e`):** los del relevo (`parental`, `not_found`, `no_source`,
`other_source`, `busy`, `off`) más `forbidden` (el papel no puede), `locked`,
`rate` y `bad`.

## 3. Arquitectura

### 3.1 Qué hay hoy

Nueve sitios abren un servidor, cada uno a su manera:

| Qué | Dónde | Escucha | Para |
|-----|-------|---------|------|
| Receptor de envío | `lib/services/cast/cast_receiver_server.dart:441-508` | red local, 48655, TLS, solo WebSocket (`:541-546` rechaza lo demás) | teléfono → TV; y TV → TV en la rama de enviar |
| Configurar con el teléfono | `lib/screens/onboarding/local_setup_server.dart:184-197` | red local, 8765 | formulario de lista y subir copia, código de 4 cifras |
| Enlace de Trakt | `lib/services/trakt/trakt_relay.dart:45-55` | red local, al azar | pasar el código |
| Consentimiento de Drive | `lib/services/drive/drive_consent_server.dart:133-135` | red local, al azar | vincular Drive |
| Pasar una copia | `lib/services/backup/backup_lan_link.dart:132-144` | red local, al azar | copia por QR |
| Enlace del informe | `lib/diagnostics/report_link.dart:27-36` | red local, al azar | descargar el diagnóstico |
| Archivos locales | `lib/services/cast/local_file_server.dart:69-73` | red local, al azar | servir un archivo al receptor |
| Apertura rápida | `lib/playback/open/quick_open_server.dart:32` | solo este aparato, en su propio hilo | bytes de vídeo para el reproductor |
| Relevo del directo, Drive | `lib/playback/live_relay/live_relay.dart:267`, `lib/services/drive/drive_stream_proxy.dart:195` | solo este aparato | bytes de vídeo |

Todos los de red local pasan ya por el mismo filtro (`lanOnly`,
`lib/security/lan_guard.dart:42-56`). Lo demás está repetido: cómo elegir
dirección, el código y su freno, las cabeceras, la página.

### 3.2 Una sola base: `LocalHub`

`lib/services/local_hub/`, Dart puro, sin Flutter, sin paquetes nuevos.

```
                       LocalHub
        ┌─────────────────┼──────────────────┐
  escucha TLS 48655   escucha HTTP 48656   registro de sesiones,
  (apps: certificado   (navegadores)        freno de intentos,
   fijado)                                  filtro de red local
        │                  │
   /  → canal de      /            → compañero (página)
        envío y       /api/ws      → compañero (tiempo real)
        relevo        /img/…       → carátulas
        (sin cambios  /x/<azar>/…  → lista, copia, Trakt, Drive, informe
         de protocolo)
```

- **Un objeto, dos escuchas.** Son dos puertos porque son dos clases de cliente
  (una app que fija el certificado y un navegador que no puede), no dos
  servidores: comparten elección de direcciones, ciclo de vida, filtro, freno y
  lista de aparatos.
- **Se extrae, no se reescribe.** La parte de «escuchar en estas direcciones y
  moverse sin cortar a nadie» sale de `cast_receiver_server.dart:441-508` a
  `LanListener`. `CastReceiverServer` deja de abrir sockets y se registra como
  manejador de la escucha TLS: su protocolo, su emparejamiento y sus tests no
  cambian. El freno (`_PinAttemptGuard`, `:1006`) pasa a ser público y común.
- **El relevo TV → TV** ya va por ese canal, así que queda dentro sin hacer
  nada.
- **Las páginas de un solo uso** (2.ª entrega) dejan de abrir su puerto y se
  montan bajo `/x/<ruta al azar>/`, con su código. Desaparecen cinco
  `HttpServer.bind` y el puerto 8765.
- **Fuera de la base, a propósito:** apertura rápida, relevo del directo y
  Drive. Mueven vídeo, solo escuchan en el propio aparato y dos corren en su
  hilo; mezclarlos con el control empeoraría la reproducción. `LocalFileServer`
  tampoco entra ahora (sirve archivos grandes con rangos); se revisa después.

### 3.3 Cómo se sirve la web

- **Empaquetada en la app:** `assets/companion/` (`index.html`, `app.js`,
  `app.css`), declarada en `pubspec.yaml:114`. Se lee una vez al abrir la
  escucha y se suelta al cerrarla.
- **Sin nada de fuera:** ni CDN, ni fuentes, ni analítica. JavaScript a mano,
  sin biblioteca ni paso de compilación; iconos como SVG dentro del HTML; fuente
  del sistema. Tope: **150 KB en total sin comprimir**, comprobado por un test.
- **Idiomas: los 10 de la app**, sin un segundo juego de traducciones. Las
  cadenas viven en `lib/l10n/src/companero/` como las demás y `/i18n.json` las
  sirve ya resueltas (mismo patrón que `SetupPageTexts`,
  `local_setup_server.dart:78`). El móvil pide su idioma si es uno de los 10; si
  no, el de la TV. Árabe con `dir="rtl"`. Revisadas a mano es/en, como el resto
  (`lib/l10n/supported_languages.dart:16`).
- **Una mano:** todo lo que se toca está en el 60 % inferior; pestañas y «Ahora
  suena» abajo; botones de 48 px o más; tema oscuro; texto de los campos a 16 px
  para que el teléfono no amplíe; sin doble toque para ampliar; vibración corta
  al pulsar donde el teléfono la permite.
- **Carátulas:** siempre por `/img/<ref>` — la TV pide la imagen y la pasa tal
  cual, sin decodificar. Así el móvil no ve nunca el servidor del proveedor y la
  política de contenido de la página puede ser «solo de aquí». Tope de 4 a la
  vez y 600 KB por imagen.

### 3.4 Cómo entran las acciones: una capa común con el asistente

Hoy hay cuatro maneras de «pedirle algo a la app» y viene una quinta:

| Quién | Cómo | Dónde |
|-------|------|-------|
| Mando | `RensiAction` → `RemoteActions.runDirectly` | `lib/input/rensi_action.dart:62`, `lib/input/remote_actions.dart:50` |
| Emisor nativo | teclas y texto; órdenes de reproducción | `lib/widgets/cast/cast_remote_input.dart:30`, `cast_playback_port.dart:67` |
| Relevo | abrir por referencia, con la lista de este aparato | `handoff_host.dart` (rama de enviar) |
| Pruebas | órdenes del puente | `lib/qa/qa_commands.dart` (solo en la variante de pruebas) |
| Asistente | herramientas con esquema (`ToolSpec`) | `assistant_provider.dart` (rama del asistente), aún sin ninguna |

**Decisión:** una capa `lib/services/commands/` (`AppCommands`) con un registro
de órdenes con nombre. Cada orden declara: nombre, esquema JSON de argumentos,
papel mínimo, si lee o cambia, y su función. Quien llama pasa un
`CommandContext` (quién: dueño, invitado, asistente u otro aparato).

- El **compañero** despacha cada método del WebSocket a una orden.
- El **asistente** genera sus `ToolSpec` del mismo registro (nombre, descripción
  y esquema ya están) y ejecuta por el mismo sitio. No escribe herramientas
  propias.
- El **relevo** usa la orden `item.open`, que es donde queda la resolución de la
  referencia y la pregunta del PIN.

Las órdenes no reimplementan nada: por debajo llaman a `RemoteActions`, a
`CastRemoteInput`, al puerto de reproducción, a `SearchRepository.search` y a
`CatalogRepository` (`continueWatching`,
`lib/repositories/catalog_repository.dart:20`). Todo lo que devuelven pasa por
un único conversor a «elemento» (§2), que es donde se garantiza que no salga
ninguna dirección ni credencial — y sirve igual para lo que se le manda al
servicio de IA.

Un cambio necesario: el puerto de reproducción hoy lo maneja la sesión de envío.
Hay que poder observar **el reproductor local** aunque nadie haya enviado nada
(`CastPlayerBridge.current`, `lib/services/cast/cast_player_bridge.dart:28`, ya
avisa de cuál es). Es la pieza con más incertidumbre de la primera entrega.

### 3.5 Ciclo de vida y consumo

- **Nada escucha de fábrica.** El puerto HTTP se abre solo si hay al menos un
  móvil emparejado o si la pantalla del QR está abierta. Interruptor en Ajustes.
- **Solo con la app abierta** en la primera entrega. Con otra app delante, la TV
  sigue localizable únicamente si ya lo estaba por el servicio de envío
  (`lib/services/cast/cast_receiver_background.dart:24`); no se añade otro
  servicio.
- **TV dormida:** no contesta; la página lo dice («La TV está apagada o Rensi
  está cerrada») y reintenta sola. Al despertar, el móvil reconecta sin volver a
  escanear. No se despierta la TV desde el móvil.
- **Cambio de red** (wifi ↔ cable): la escucha se mueve sin cortar, como hoy
  (`cast_receiver_server.dart:466`). Si cambia la dirección de la TV, el móvil
  tiene que escanear otra vez: la sesión va ligada a la dirección. Recomendación
  al dueño: fijar la dirección de las TV en el router.
- **Consumo en la TV de 32 bits y 2,4 GB:** en el hilo principal, sin hilo
  nuevo (necesita el estado de la app y cada orden es corta). En reposo, un
  socket a la escucha. Topes: 6 sesiones guardadas, 4 conexiones vivas, 20
  órdenes por segundo por conexión, respuestas de 64 KB, posición una vez por
  segundo (el móvil interpola), búsqueda de 30 en 30 y con 250 ms de espera en
  el móvil. Mientras el reproductor está **abriendo** un título, la búsqueda y
  las carátulas esperan: la apertura manda. Son topes de diseño, sin medir.

## 4. Seguridad

Amenaza realista: una página de internet abierta en un navegador de la casa que
intenta hablar con la TV, y alguien en la wifi (una visita). No se defiende de
quien puede leer el tráfico de la wifi: va en HTTP (hecho 1) y se dice.

- **Solo red local.** `lanOnly` en las dos escuchas. Sin UPnP ni nada que abra
  el router.
- **Emparejar por QR.** El QR lleva `http://<ip>:48656/#p=<ficha>`: 128 bits al
  azar, un solo uso, 2 minutos, y cambia al usarse o al cerrar la pantalla. Va
  en el fragmento, que no viaja en la petición; la página lo cambia por la
  sesión y lo borra de la barra. Sin cámara: la dirección escrita y un código de
  6 cifras con el freno que ya existe (5 intentos en 15 min, bloqueo creciente).
- **Sesión.** 256 bits al azar en una cookie `HttpOnly; SameSite=Strict`, 30
  días desde el último uso. La TV guarda solo su huella, cifrada, junto a los
  aparatos de confianza del envío (`lib/services/cast/cast_trust_store.dart`) y
  **fuera de la copia de seguridad**.
- **Revocable.** Ajustes › Compartir enseña cada aparato (nombre deducido del
  navegador, último uso, papel) con «Olvidar» y «Olvidar todos». Al olvidar, la
  conexión se corta en el acto (`bye: revoked`).
- **Límite.** 6 aparatos. El séptimo pide en la TV sustituir al que lleva más
  tiempo sin usarse.
- **Páginas de fuera.** Cuatro barreras:
  1. `Host` debe ser una dirección, no un nombre (`lan_guard.dart:33`): corta el
     DNS rebinding.
  2. `Origin` debe ser exactamente el de la propia página en `/api/ws` y en todo
     `POST`; si falta o es otro, 403.
  3. Nunca se emite una cabecera `Access-Control-Allow-*`, y los `POST` exigen
     `application/json`: un formulario de otra página no llega.
  4. La cookie es `SameSite=Strict`.

  Además: `Content-Security-Policy: default-src 'self'; frame-ancestors 'none'`,
  `X-Content-Type-Options: nosniff`, `Referrer-Policy: no-referrer`, y
  `Cache-Control: no-store` en todo lo que no sea un recurso con huella.
- **Ni credenciales ni direcciones del proveedor.** Ninguna respuesta lleva
  servidor, usuario, clave, dirección de reproducción ni de carátula. Lo
  garantiza el conversor único (§3.4) y lo vigila un test con una lista
  «canario» (§5). No existe ninguna orden que lea un ajuste secreto: la clave
  del asistente se puede **escribir** desde el móvil y nunca leer.
- **Control parental.** La búsqueda ya excluye lo bloqueado. Abrir algo
  protegido responde `parental` y **el PIN se pide en la TV**; el móvil no lo
  escribe nunca: `text.set` se rechaza si el campo con foco es el PIN parental o
  el bloqueo de la app. Con la app bloqueada, el compañero solo enseña
  «Desbloquea en la TV». Historial y «Seguir viendo» siguen las reglas de la TV
  porque salen del mismo código.
- **Dueño e invitado.** El papel existe desde la primera entrega aunque solo se
  emita «dueño».

  | | Dueño | Invitado |
  |---|---|---|
  | Cómo entra | QR de Ajustes (tras el bloqueo de la app, si lo hay) | QR «Invitado» |
  | Dura | 30 días sin uso | hasta cerrar la app o 12 h |
  | Mando, teclado, pausa y salto | sí | sí |
  | Buscar, proponer, votar | sí | sí |
  | Reproducir directamente | sí | solo si el dueño lo permite |
  | Seguir viendo, historial, Ver después | sí | no |
  | Pegar claves, añadir lista, enviar enlaces | sí | no |
  | Ajustes, aparatos, borrar | sí | no |

- **Riesgo que queda:** lo que se pegue (clave del asistente, usuario y clave de
  la lista) cruza la wifi de casa sin cifrar, igual que hoy con «Configurar con
  el teléfono». Se avisa en esa pantalla con una frase.

## 5. Pruebas

**Sin TV:**

- **Base y seguridad, Dart puro** (`test/services/local_hub/`): rutas;
  emparejamiento (un solo uso, caducidad, freno); tabla de `Host` × `Origin` ×
  cookie × tipo de contenido con su código esperado; atributos de la cookie;
  límite de aparatos; olvidar corta la conexión; tabla de papeles × órdenes.
- **Extremo a extremo en el mismo proceso:** `LocalHub` en `127.0.0.1:0` con una
  app simulada detrás de `AppCommands` (como el reproductor simulado de
  `test/services/cast/v2/cast_v2_e2e_test.dart`) y un cliente con `HttpClient` y
  `WebSocket` que hace de navegador: emparejar, buscar, abrir, pausar, recibir
  posición, reconectar.
- **Canario de privacidad:** una lista con servidor, usuario y clave
  reconocibles; se recorren todas las rutas, métodos y eventos y se falla si
  alguna de las tres cadenas aparece (como
  `test/services/cast/cast_privacy_test.dart`).
- **Dos instancias:** dos bases en `127.0.0.1` con puertos distintos hacen de
  salón y dormitorio; un cliente emparejado con las dos (idea 11) y el relevo
  entre ellas.
- **Que el envío no cambia:** los tests de `test/services/cast/` pasan sin
  tocarlos tras extraer `LanListener`.
- **La web:** `tool/companion_dev.dart` arranca la base con la app simulada e
  imprime la dirección de emparejar; se abre en un navegador de escritorio en
  modo móvil. La lógica de `app.js` (estados, reconexión, cola de órdenes) va en
  funciones puras probadas con `node --test` (node ya está en la máquina). Tests
  de peso (150 KB) y de que toda clave de texto existe en los 10 idiomas
  (`tool/l10n_check.dart`).
- **Pantalla de la TV:** test de foco de «Compañero en el móvil» con cruceta.

**Lo que solo puede validar el dueño, con su móvil en su wifi:**

1. Escanear el QR con la cámara y entrar sin avisos del navegador, en cada TV.
2. Que la cruceta responde sin retraso apreciable y el teclado escribe en el
   buscador de la TV (incluido el dictado).
3. Buscar una película, «Ver en la TV», pausar y saltar desde el móvil; y una
   serie empezada desde «Seguir viendo».
4. Bloquear el móvil un minuto y volver: reconecta sola.
5. Apagar y encender la TV: el móvil vuelve sin escanear.
6. Mientras se busca desde el móvil, que la película en la TV de 32 bits no
   tartamudea.
7. «Olvidar» el móvil en la TV y ver que deja de entrar.

## 6. Preguntas para el dueño

1. **¿Invitados sí o no?** Si en casa solo la manejan él y los suyos, la idea 13
   y el papel de invitado se quedan fuera y el diseño se simplifica. Por
   defecto: el papel queda previsto pero no se construye.
2. **¿Puede el móvil pegar claves por la wifi sin cifrar?** (clave del
   asistente, usuario y clave de la lista). Hoy ya pasa con la lista. Si
   prefiere que no, la idea 6 se limita a texto corriente y códigos de Trakt y
   Drive. Por defecto: sí, con aviso.
3. **¿La dirección de las TV es fija en su router?** Si no, cada vez que cambie
   hay que volver a escanear. No cambia el diseño, pero sí si merece la pena
   añadir un nombre fijo por TV más adelante.
