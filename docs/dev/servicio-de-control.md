# Servicio de control: la base común

Una sola base para todo lo que le pide algo a la app desde fuera: otra TV
(«Enviar a…», «Traer aquí»), la app Rensi del móvil, la página del navegador
por QR y, cuando exista, el asistente. Dueño de la base: la rama
`feat/enviar-tv-a-tv`.

```
   otra TV ──┐                           ┌── AppCommands (registro de órdenes)
 app móvil ──┼─ puerta cifrada (48655) ──┤      item.open · player.now · …
             │  WebSocket + TLS fijado   │
 navegador ──┴─ puerta HTTP (48656) ─────┘   sesiones · avisos · freno
                 /api/v1/…  (tramo B6)
```

Dos reglas que no se negocian:

1. **La TV resuelve; quien pide solo nombra.** Por ninguna puerta viajan el
   servidor, el usuario, la clave ni una dirección del proveedor. Viaja una
   referencia (`HandoffRef`) y la resuelve quien recibe, con SU lista.
2. **TV ↔ TV y la app del móvil van SOLO por la puerta cifrada.** La puerta
   HTTP es para navegadores, con un papel con menos permisos.

## Estado por tramos

| Tramo | Qué | Estado |
|---|---|---|
| B1 | Registro de órdenes `AppCommands`; órdenes del relevo | **hecho, API congelada** |
| B2 | Puerta cifrada genérica (`cmd` / `cmd_result` / `event`) y `HubClient` | **hecho, API congelada** |
| B3 | Registro de sesiones `HubSessions`: papel, cara, caducidad, permisos por pase, avisos, «Olvidar» | hecho |
| B4 | Avisos `HubEvents` y suscripción «player» | hecho por la puerta cifrada |
| B5 | `LanListener`: una sola pieza abre puertos; guarda de `HttpServer.bind` | hecho (los 7 servidores antiguos, apuntados para migrar) |
| B6 | Puerta HTTP `HubGate` + `LocalHub`: emparejar, socket de órdenes, página de un solo uso | hecho; falta la página (cara web) |
| B7 | Batería de contrato por las dos puertas | pendiente |
| — | Migrar los servidores sueltos; quitar usuario y clave del LOAD teléfono → TV | después de B5/B6 |

## API congelada (B1 + B2)

Cambiarla exige avisar a los autores de las caras. Añadir órdenes, códigos y
campos opcionales no es cambiarla.

### `lib/services/commands/app_commands.dart`

```dart
enum CommandRole { owner, device, web, guest, assistant }
enum CommandFace { local, tv, app, web, mcp }

abstract final class CommandRoles {       // conjuntos habituales
  static const devices;                   // owner, device
  static const members;                   // + web, assistant
  static const everyone;                  // + guest
}

abstract final class CommandError {       // códigos comunes
  unknown, forbidden, bad, rate, locked, off, failed, timeout, unreachable
}

class CommandContext {
  const CommandContext({required CommandRole role, CommandFace face,
      String deviceId, String deviceName, String Function(String url)? urlKey});
}

class CommandResult {
  const CommandResult.ok([Map<String, dynamic> data]);
  const CommandResult.error(String error, [Map<String, dynamic> data]);
  bool get ok;  String? error;  Map<String, dynamic> data;
  Map<String, dynamic> toJson();                       // {ok, e?, r?}
  factory CommandResult.fromJson(Map<String, dynamic>);
}

enum ArgType { string, integer, boolean, map, list }
class CommandArg { const CommandArg(ArgType type, {bool required, int max}); }

class AppCommand {
  const AppCommand({required String name,            // «área.verbo»
      required Set<CommandRole> roles,               // nunca vacío
      required CommandRun run, bool mutates = true,
      Map<String, CommandArg> args, bool Function()? enabled});
}

class AppCommands {
  static final AppCommands instance;
  void register(AppCommand c);   void registerAll(Iterable<AppCommand> c);
  void unregister(Iterable<String> names);
  List<String> namesFor(CommandRole role);
  Future<CommandResult> dispatch(CommandContext c, String name,
      [Map<String, dynamic> args]);                   // nunca lanza
}
```

**Cómo añade órdenes otra área:** un archivo propio
`lib/services/commands/areas/<área>_commands.dart` con una función que devuelve
`List<AppCommand>`, y su registro al arrancar. Cada `AppCommand` lleva `roles:`
justo después de `name:` (un test lo exige). Una orden devuelve **códigos y
datos**, nunca frases: el texto lo pone cada cara desde sus `.arb`.

### Órdenes del relevo (`areas/handoff_commands.dart`)

| Orden | Argumentos | Respuesta | Papeles |
|---|---|---|---|
| `item.open` | `{ref, pos?}` | `{code: opened}` · error `parental`, `no_source`, `other_source`, `not_found`, `rejected`, `busy` | todos |
| `player.now` | — | `{code: playing, ref, pos}` · error `nothing` | todos menos invitado |
| `player.release` | — | `{code: released}` | todos menos invitado |

Las tres dependen del interruptor `cast_handoff` (nace apagado): apagado,
contestan `off` y la TV no anuncia la capacidad `cmd`.

`ref` (`HandoffRef`, `lib/services/cast/cast_handoff.dart`):
`{ct: live|vod|series, id?, uk?, sid?, s?, e?, title?, st?, src}`. `id` es el
id del catálogo Xtream (letras, cifras, `_ . -`; 64 como mucho); en una lista
M3U no hay `id` sino `uk`, la huella de la dirección con la clave de la
conexión; `src` es la huella de la lista. Una referencia que no cumple esto no
se envía ni se acepta.

### `lib/services/local_hub/hub_client.dart`

```dart
class HubIdentity { const HubIdentity({required String name,
    required String deviceId, String source}); }

abstract class HubTrust {                 // pases guardados
  Future<Set<String>> ids();
  Future<String?> tokenFor(String deviceId);
  Future<void> save(String deviceId, String token, {String name});
}

enum HubLink { ready, needsPin, unsupported, unreachable }

class HubClient {
  HubClient({required CastSenderChannel Function() newChannel,
      required HubTrust trust, required HubIdentity identity,
      int attempts = 3, Duration connectTimeout, retryPause, replyTimeout});

  Future<HubLink> connect(CastDevice device);   // reintentos acotados
  Future<HubLink?> pair(String pin);            // null = código incorrecto
  Future<Map<String, dynamic>> call(String name,
      [Map<String, dynamic> args]);             // {ok, e?, r?}; nunca lanza
  Stream<Map<String, dynamic>> get events;      // {ev, d}
  Future<String> urlKey(String url);
  Future<String Function(String url)> urlKeyer();
  CastDevice? get device;  String get peerId;  String get peerName;
  Future<void> close();
}
```

El relevo añade encima, como extensión (`lib/services/cast/handoff_client.dart`):
`seal(draft)`, `push(ref, posMs)`, `pull()`, `release()`.

El descubrimiento no está en el cliente: lo da `PhoneSenderService.discover()`
(mDNS `_rensi-cast._tcp`), y sirve igual en TV y en móvil.

## Añadidos tras congelar (todos aditivos)

- **`player.now` dice si ya se ve**: campo `st` = `opening` | `playing`
  (`HandoffReply.state`, `reallyPlaying`). `playing` = primera imagen o primer
  avance real y sin cargar. `item.open` sigue contestando `opened` al abrir la
  pantalla: quien envía pregunta `player.now` (o se suscribe a `player`) y
  **solo suelta lo suyo con `st: playing`**. Un aparato anterior no manda
  `st`: se da por bueno, como hasta ahora.
- **Avisos del relevo con presentador**: `AppHandoffHost.notices`
  (`HandoffNotices`: `received`, `movedAway`, `pinAsked`). Null = la tarjeta de
  siempre.
- **Áreas de otras caras**: `CommandArea(names, build)` y
  `CastReceiverRuntime.areas.add(...)` antes de arrancar el receptor; el
  runtime hace `AppCommands.install(area)` en cada arranque.
- **Interruptor «Conectar el móvil»**: preferencia `companion_control` (nace
  apagada; viaja en la copia) y `CastReceiverRuntime.companionOn`. La TV
  anuncia `cmd` si está encendido este o `cast_handoff`. Cada orden sigue
  mirando SU interruptor (`enabled:`), así que encender uno no abre el otro.
- **Avisos**: `AppCommands.instance.events` (`HubEvents`):
  `publish(tema, (contexto) => datos)`; temas `player`, `state`, `notice`,
  `text` (`HubTopic`). Órdenes `events.subscribe {topics}` y
  `events.unsubscribe` (todos menos invitado; 8 conexiones suscritas como
  mucho). Llegan por `HubClient.events` como `{ev, d}`. «player» se alimenta
  solo, una vez por segundo y solo si alguien escucha, con lo mismo que
  `player.now` más `dur`, `playing`, `buffering`, `rate`; no repite lo que no
  cambió.
- **Cara `tv`**: quien pide dice en su saludo la capacidad `tv`
  (`HubIdentity.tv`) y el contexto lleva `CommandFace.tv`. Es informativo (lo
  declara él): los permisos van por el PAPEL, que sale del pase guardado.
- **Sesiones** (`lib/services/local_hub/hub_sessions.dart`): `HubSession
  {token, pairedAt, name, deviceId, role, face, lastSeen}`; `HubSessions.add /
  identify / touch / revoke / revokeAll / prune`. Aparatos con la app: sin
  caducidad, hasta «Olvidar». Navegador: 30 días sin uso. Visita: 12 h. Tope
  de 6 pases ligeros. `CastReceiverRuntime.sessions` y `trustedPhones` leen de
  ahí; `forget` corta la conexión abierta en el acto.
  Además: `HubSession.id` (estable, no es el pase), `allowed`
  (`HubPermission.send | bring | control`; null = todo lo de su papel),
  `lastUsedAt`; `HubSessions.forget(id)`, `setAllowed(id, permisos)`,
  `notices` (`HubNotice.connected | forgotten | refused | typing`, con nombre);
  `CastReceiverRuntime.isConnected(sesión)`. Cada orden declara el permiso
  que necesita (`AppCommand.permission`); sin él → `forbidden`. `typing` sale
  cuando llega al canal cifrado alguien sin emparejar (sin nombre: aún no se
  sabe quién es); la puerta HTTP no lo emite.
- **Copia de seguridad**: los pases NO viajan. Los que guarda quien envía
  (`CastTrustStore`) y los que emite la TV (`cast.tv.tokens`), igual que el
  certificado y el id de la TV, están en el almacén cifrado del sistema, no en
  las preferencias: no hay clave que excluir.

## Reglas que la base hace cumplir (tras la revisión de seguridad)

Ninguna depende de que cada orden se acuerde: están en el despacho y en la
emisión de avisos.

- **App cerrada con PIN** (`AppCommands.locked`): toda orden de fuera contesta
  `locked` y no sale ningún aviso. Si la app se cerró estando en segundo
  plano, puede tardar hasta 2 s en notarse (la comprobación se cachea).
- **Canario** (`AppCommands.secrets` + `leaks`): no se envía (la orden
  contesta `failed`) una respuesta o un aviso en el que algún VALOR de texto
  (no las claves ni los números; sin distinguir mayúsculas; también
  descodificado de `%xx`) sea: una dirección con esquema que no sea
  `https://image.tmdb.org/…`; exactamente el usuario, la clave o el servidor
  de alguna lista guardada; o uno de ellos como trozo de algo con forma de
  dirección o ruta (`host:8080/live/u/p/1.ts`, `//host/…`, `a=b&c=d`). Un
  título que contiene el nombre de usuario como palabra suelta NO es fuga. Se
  apuntan los de TODAS las listas guardadas (se releen cada 30 s).
- **«Reproduce algo que no cuenta»**: si lo que se ve está oculto o no deja
  rastro, `player.now` contesta `{code: playing, st}` SIN `ref` ni posición.
  `push()` lo usa para saber que lo enviado ya se ve; `pull()` lo da como
  `nothing` (no hay qué traerse); `playingNow()` lo devuelve tal cual. El
  aviso `player` tampoco lleva entonces `dur` ni `rate`.
- **Avisos con permiso e interruptor por TEMA**: `HubEvents.define(tema,
  regla)`; un tema sin declarar no lo escucha nadie. La regla se mira al
  suscribir Y en cada envío, con el pase releído (`CommandContext.refresh`):
  «Olvidar», quitar un permiso o apagar valen desde el siguiente aviso.
  `player`: quien puede `bring` con `cast_handoff`, o `control` con
  `companion_control`. Los temas `text` y `state` los declara su área.
- **Apagar `companion_web`** cierra los sockets abiertos y rechaza órdenes.
- **`item.open` de una en una** por cualquier puerta (`busy`) y **10 por
  minuto entre todos** (`rate`): abrir puede hacer que la TV consulte a su
  proveedor.
- **Un solo paso hacia el proveedor** (`lib/services/commands/provider_gate.dart`,
  `ProviderGate.series`): lo que alguien de fuera haga consultar a la TV (los
  episodios de una serie que aún no abrió) sale por ahí, lo pida `item.open`
  o la búsqueda de la cara app: una consulta en vuelo por serie, lo contestado
  (también «no hay» y el fallo) vale 10 minutos, 6 por minuto entre todos y 2
  por quien pregunta, y nunca se fuerza a repetir. Pasado el tope, `rate`.
- **El origen solo suelta cuando el destino YA reproduce**: `push()` de la
  extensión del relevo no contesta `opened` hasta ver `st: playing` en
  `player.now`; si no llega en 20 s pide `player.release` al destino y contesta
  `timeout`. Quien use `call('item.open')` a mano tiene que hacer lo mismo.
- **El `deviceId` no da derecho a nada**: lo declara quien llega. Ya no retira
  el pase de otro aparato que diga el mismo; un aparato que vuelve a
  emparejarse retira su pase viejo solo si DEMUESTRA que lo tenía
  (`pass.retire`, abajo); si no, se queda en la lista hasta «Olvidar».
- **Cada puerta, sus pases**: el de un navegador no vale por el canal cifrado
  (ni al reiniciar) y el de un aparato no vale por HTTP. Dos pestañas por pase.
- **Guarda de puertos**: cuenta cada mención de una clase que abre puertos
  (también tear-offs, alias y sockets crudos), por archivo y con tope.

### Traspasos que aún no reproducen

`lib/services/cast/handoff_pending.dart`. Un envío puede quedarse «a medias»
en el destino: esperando su PIN parental, o con la pantalla abierta sin llegar
a sonar porque la app estaba en segundo plano. Eso **caduca solo a los 75 s**
(quien envía espera 90) y se puede retirar:

- `item.open` → error `parental` con `r: {id, ttl}` (`HandoffReply.pendingId`,
  `pendingSeconds`).
- `handoff.cancel {id}` (permiso `send`): retira ESA espera: quita la pregunta
  del PIN o la pantalla sin sonar. No toca lo que el destino esté viendo por
  su cuenta (no es `player.release`). Sin esa espera: error `nothing`.
- `player.release` con nada sonando retira también lo que esté esperando.
- Caducada o retirada, un PIN puesto después NO arranca nada.
- Para la cuenta atrás: `AppHandoffHost.pending` (`ValueListenable` con
  `{id, from, title, deadline, asksPin}`). La base no la pinta: es de las
  pantallas de TV.

### Envíos cruzados, y enviar mientras se graba (este último, sin hacer)

- **Dos envíos cruzados** (A→B y B→A a la vez) acaban en UN flujo: sigue el
  del aparato de identificador menor. HECHO (`HandoffOutgoing`): quien recibe
  dice en su saludo `sdid`, el id con el que se presenta cuando envía él; al
  llegar un `item.open` de un aparato al que se está enviando, el de id menor
  lo rechaza con `busy` y sigue con el suyo; el de id mayor lo acepta, y su
  propio envío recibe ese `busy`.
- **Enviar mientras el origen graba**: el envío no suma conexiones al
  terminar (el origen suelta la suya), pero mientras el destino abre hay una
  de más. Regla: si grabaciones en curso + 2 supera el tope de la cuenta (3),
  el envío se rechaza en el origen con el motivo `connections`, antes de
  pedir nada. Lo tiene que aplicar quien conoce las grabaciones (el
  controlador de envío, con la rama de grabación): la base no las ve.

### Pases de una versión anterior

Un pase guardado sin lista de permisos (`can`) es de la versión publicada,
cuando solo existía enviar. Al cargarlo queda con `send` y `bring`, SIN
`control`, hasta que el dueño se lo conceda en la TV (`setAllowed`). Los pases
nuevos se guardan siempre con su lista escrita, así que no se vuelven a migrar.

### Decisiones con las caras

- **Una orden, un interruptor.** `item.open` / `player.now` / `player.release`
  son de «Enviar a otro aparato» (`cast_handoff`, permisos `send` / `bring`).
  La cara app añade `item.watch {ref, pos?}` y `player.stop` con
  `companion_control` y permiso `control`, sobre el mismo `AppHandoffHost`.
  No se mezclan interruptores en una misma orden.
- **Enganche al arrancar**: `CastReceiverRuntime.beforeStart.add((runtime) { … })` (se
  ejecuta antes de cada arranque; idempotente) y, dentro, `areas.add(...)` y
  `AppCommands.instance.events.define(...)`.
- **Pegar claves desde la web** (`text.offer {value}` → `accepted` ·
  `rejected | timeout | no_field`): la orden vive en el área de texto (cara
  app); la pregunta en pantalla la pinta la cara de pantallas de TV detrás de
  una interfaz que declara el área de texto. La base no la implementa: ya
  garantiza que el valor no vuelve en ninguna respuesta ni aviso si coincide
  con un secreto apuntado.

### Límites conocidos (documentados, no corregidos aquí)

- El primer emparejamiento por código no autentica a la TV ante quien envía y
  el código se puede adivinar sin conexión por quien esté en medio en ese
  instante (heredado del protocolo publicado).
- El tope de 20 intentos por minuto entre todas las direcciones en
  `/api/v1/pair` deja que cualquiera de la red local impida emparejar un
  navegador mientras insista (no da acceso; el QR nuevo vuelve a valer al
  minuto).
- Pases repetidos: al emparejarse con código, la app nueva pide
  `pass.retire {p}` por la conexión ya autenticada, con
  `p = HMAC-SHA256(pase viejo, pase nuevo)`. El receptor lo compara con sus
  pases vivos del mismo papel (todos, en tiempo constante), retira el que
  coincida y contesta siempre `ok`; tres intentos por pase. Lo anuncia con la
  capacidad `pass_retire` y vale también con el relevo apagado. Solo retira: el
  pase nuevo no hereda los permisos del viejo. La 2.24.1 no puede dar la
  prueba: sus entradas repetidas siguen hasta «Olvidar», y la pantalla las
  agrupa por `deviceId` SOLO al pintar. Tampoco se retira si el aparato ya no
  guarda el pase viejo (datos borrados).
  Si el teléfono estaba enviando con el pase viejo y «Enviar a…» vuelve a
  emparejarse con código, su conexión se cierra (el pase ya no vale) y al
  reconectar usa el pase que haya en el almacén en ese momento.
- El código de 6 cifras de la TV (canal cifrado) se frena por conexión y
  vale hasta el siguiente emparejado. El de la puerta HTTP: 5 fallos lo
  queman, 6 intentos por minuto y dirección y 20 por minuto entre todas.
- La cookie del navegador va en claro y los navegadores no la separan por
  puerto: otra página servida desde la MISMA IP en otro puerto la recibiría.
- Los 7 servidores antiguos siguen escuchando en todas las interfaces
  (pendiente en `feat/servicio-control-migracion`).
- **LOAD teléfono → TV sin credenciales, con prueba**: a una TV que anuncia
  `load_proof`, el teléfono manda el LOAD sin dirección, usuario ni clave y
  con `sp` = HMAC-SHA256(clave de ESTA conexión, dirección + usuario + CLAVE
  de la lista) (`loadSourceProof`). La TV lo compara con sus listas Xtream:
  si casa, usa las suyas; si no, contesta `need_creds` y el teléfono repite
  el LOAD con credenciales, como siempre. La TV NO anuncia qué listas tiene.
  Por qué no abre nada nuevo: la prueba solo casa si quien envía tiene también
  la clave de esa lista, es decir, si podría mandar ese mismo LOAD con
  credenciales; no vale en otra conexión ni permite reconocer la lista en otra
  casa; y tras 5 pruebas falladas esa conexión ya no casa con nada (no sirve
  para probar claves). Con una TV anterior (2.24.1) las credenciales viajan
  directamente; un teléfono anterior manda las suyas y valen.
- **La huella `castSourceKey`** (saludo y LOAD, del protocolo publicado) es un
  SHA-256 sin sal de dirección y usuario: igual en todas las casas y
  comprobable por quien los adivine. **No es anónima.** Se queda como en la
  versión publicada por compatibilidad con la 2.24.1 (sincronía de historial)
  y nada decide con ella; se retirará cuando la 2.24.1 deje de existir.
- **La puerta de todo LOAD** (`lib/services/cast/cast_load_gate.dart`,
  `CastReceiverSession.admit`): todo envío del teléfono, traiga credenciales
  o prueba, pasa por las reglas de LA TV antes de tocar lo que suena:
  1. app cerrada con su PIN → rechazado (`locked`);
  2. la TV tiene esa lista y ya ocupa las conexiones de la cuenta (descargas;
     el reproductor no cuenta, es lo que se sustituye) → `busy`;
  3. sin PIN parental en la TV, o dado hace poco → se reproduce como siempre;
  4. con PIN: si algo de lo enviado está en una categoría oculta o con
     candado, es un canal con candado, o la TV no lo sabe clasificar (no tiene
     esa lista, no encuentra el título, es un archivo del teléfono) → se pide
     el PIN **en la TV**. Es la misma espera de los traspasos: caduca a los
     75 s, y «parar» u otro envío la retiran. Sin PIN bueno no arranca nada
     (`parental`). Lo que sonaba sigue sonando mientras se decide.
  Cada elemento se clasifica por SU id en la lista de la TV (un episodio, por
  la serie a la que de verdad pertenece, no por la que diga el envío).
  - **El control no cambia de manos hasta admitir** (`deferControl`,
    `CastLoadRequest.takeControl`): un envío rechazado no expulsa a quien
    controlaba, y de él no se guardan credenciales ni se toca el historial
    (`onAdmitted`).
  - **Lo que se añade después** (`queue_append`, `queue_insert`, y los
    episodios que la TV busca sola) pasa por la misma clasificación
    (`admitMore`). Aquí NO se pregunta: una pregunta en mitad de la
    reproducción provocada desde fuera sería una molestia a distancia; lo que
    pediría PIN no se añade y quien lo pidió recibe
    `error {e: queue, code: parental}`. Red de seguridad: solo se salta a
    elementos que pasaron la puerta.
  - **Las órdenes sobre lo que suena** las sigue dando cualquier aparato
    emparejado, como un mando más (igual que antes). Una excepción: un
    teléfono al que se le rechaza un envío recibe `ended` y contesta `stop`
    (así lo hace la 2.24.1); ese primer `stop` de ese pase, en los 30 s
    siguientes (un teléfono dormido mientras la TV preguntaba contesta
    tarde), se descarta: no corta lo que envió otro. Pasado ese momento,
    su `stop` vale como el de cualquiera.
  - **«Parar» de quien tiene un envío esperando en la puerta** (quizá con la
    pregunta del PIN en pantalla) cancela ESE envío y retira su pregunta; no
    para lo que suena de otro. Y al revés: el «parar» de un pase solo cancela
    la espera de ESE pase; si el teléfono 1 para lo suyo, la pregunta del
    teléfono 2 sigue en pantalla.
  - **Un envío que espera y lo sustituye el de otro aparato** recibe
    `error {code: rejected}` + `ended` (o `state` si lo que suena es suyo):
    no se queda esperando. Si lo sustituye otro envío del MISMO pase no se le
    dice nada: su «parar» de respuesta cancelaría el envío nuevo.
  - **Al añadir, elemento a elemento**: entra lo limpio de la tanda; si algo
    no entra, quien envía recibe el error y la cola que de verdad quedó
    (`queue`), con la que el emisor se vuelve a cuadrar. Las inserciones se
    aplican en orden de llegada.
  - **Series que la TV nunca abrió**: no guarda sus episodios, así que los
    pide a SU proveedor (una consulta por serie, por el paso común
    `ProviderGate.series`: el mismo tope que el relevo; un fallo del
    proveedor se recuerda 45 s, un «no hay», 10 min) y clasifica cada episodio por la serie a la que de verdad
    pertenece. Cuesta hasta 8 s antes de abrir, la primera vez que llega una
    serie que la TV no conocía. Si el proveedor no contesta, queda sin
    clasificar (pide PIN).
  - **Frenos**: tres preguntas por aparato (por su pase) y minuto; tras un
    «no» o caducar, el mismo envío se rechaza sin preguntar durante 30 s (la
    2.24.1 reenvía sola el LOAD 7 s después de reconectar: no pone la pregunta
    en bucle; si la pregunta se retiró por un «parar» u otro envío, reenviar
    sí vuelve a preguntar); un envío que deja de ser el último mientras se
    mira no llega a preguntar.
  - **La pregunta dice desde qué aparato y qué**: el título solo si no es
    algo que la TV protege (entonces, «contenido protegido»). Mismo dato en
    `AppHandoffHost.pending` (`from`, `title`).
  - **El plazo de gracia del PIN es global**, como en la TV a mano: dado el
    PIN, durante ese plazo cualquier envío de cualquier aparato emparejado
    suena sin preguntar.
  Quien envía recibe `error {e: load, code: parental, ttl: 75}` al empezar la
  pregunta y `error {e: load, code: parental|locked|busy|rejected}` si no se
  reproduce, seguido de `ended` (salvo que lo que suena sea suyo: eso sigue).
  El emisor nuevo lo pinta: «Escribe el PIN en <TV>» con cuenta atrás, y un
  aviso con el motivo si no se reproduce (`CastSenderChannel.onLoadRefusal`).
  **Un teléfono 2.24.1** no entiende `error`, pero sí `ended`: deja de
  esperar. Mientras la TV pregunta ve «cargando».
  Consecuencia a saber: en una TV con PIN parental, un envío desde un
  teléfono con OTRA lista pide el PIN de la TV (una vez por plazo de gracia),
  y pasado ese plazo su cola deja de crecer hasta el siguiente envío.
  `lib/main_tv.dart` (prototipo antiguo del receptor) no pasa por esta
  puerta: no se compila en la app (solo con `-t lib/main_tv.dart`).

## Puerta HTTP (navegadores)

`lib/services/local_hub/{lan_listener,hub_gate,local_hub}.dart`. Puerto 48656
(otro si está ocupado), solo en las direcciones privadas del aparato y solo
mientras hace falta: hay invitación en pantalla, hay una página de un solo uso,
o hay un navegador con pase y `companion_web` encendido (nace apagado).

```
POST /api/v1/pair    {s | code, name}   → 200 {ok, r:{role, commands}} + cookie
POST /api/v1/leave                      → olvida este navegador
GET  /api/v1/ws      (cookie)           → {i, m, a}  ⇄  {i, ok, e?, r?}   ·   {ev, d}
GET|POST /o/<ruta>                      → página de un solo uso
GET  /api/v1/me      (cookie)           → 200 {ok, r:{role, commands, tv?}} · 401 · 404 apagado
GET  lo demás                           → `HubPages` (archivos de la cara web) o 404
```

```dart
// LocalHub.current (lo pone CastReceiverRuntime al arrancar; runtime.hub)
Future<({Uri uri, String code, DateTime expires})?> invite({CommandRole role, Duration life});
void closeInvite();
Future<OneTimeSession?> publishOnce({required OneTimePage page,
    required Future<OneTimeReply> Function(Map<String, String>) onSubmit,
    Duration life, int maxTries});
```

- **Archivos de la página** (`hub_pages.dart`): `HubPages({ruta: HubPage(tipo,
  bytes)})`; solo ruta exacta, `/` = `/index.html`. `runtime.loadCompanionPages()` (lo llama la cara web
  desde su enganche de `beforeStart`) los carga de
  `assets/companion/manifest.json` (`{"v": n, "files": {"/index.html":
  "text/html; charset=utf-8", …}}`) + `assets/companion<ruta>`. CSP fija, con
  `connect-src 'self' ws://<Host>` solo si el `Host` es una IP con puerto.
- **Invitación**: el QR lleva un secreto de 128 bits tras `#` (el navegador no
  lo manda al pedir la página); quien no escanea escribe 6 cifras. Un uso,
  5 minutos, 5 fallos la queman, 6 intentos por minuto y dirección.
- **Pase de navegador**: cookie `HttpOnly; SameSite=Strict; Path=/api`. Papel
  `web` (o `guest`), nunca `device`. Ese pase NO vale por la puerta cifrada, y
  el de un aparato con la app no vale por esta.
- **`Origin` = `Host`** en `pair`, `leave` y el socket: otra web abierta en el
  mismo navegador no puede usar la cookie ni probar códigos. El `Host` ya
  viene filtrado a direcciones locales (`lan_guard.dart`, contra DNS
  rebinding).
- El pase se vuelve a mirar en CADA orden: «Olvidar» cierra el socket y los
  permisos cambian en la siguiente.
- Por aquí `CommandContext.urlKey` es null: no hay huellas de dirección, así
  que una lista M3U no se resuelve desde el navegador; y ninguna orden devuelve
  direcciones ni credenciales (regla 1).
- Va **en claro**: quien escuche la red de casa puede ver la cookie y lo que
  se pide. Por eso el papel `web` tiene menos permisos y caduca a los 30 días
  sin uso. No se puede dar HTTPS de confianza a una IP local sin avisos del
  navegador.

## Página local de un solo uso

Para lo que hoy abre su propio servidor a fin de recibir UN dato desde el
teléfono: unirse a un grupo, la clave del asistente, el código de Trakt o de
Drive. Nadie más abre puertos: se publica una página en la puerta HTTP.

```dart
// lib/services/local_hub/one_time_page.dart
class OneTimePage {
  const OneTimePage({required String html,       // página completa, sin red externa
      Map<String, int> fields = const {},        // campo → largo máximo aceptado
      int maxBytes = 4096});
}

class OneTimeReply {
  const OneTimeReply.done([String html]);        // se acabó: la página se retira
  const OneTimeReply.retry(String code,          // cuenta como intento fallido;
      [String html]);                            // la página sigue en su dirección
}

abstract class OneTimeSession {
  Uri get address;                               // http://<ip-local>:<puerto>/o/<ruta>
  DateTime get expires;
  Future<void> get closed;                       // usada, caducada, agotada o cerrada
  Future<void> close();
}

// En LocalHub. null si no hay red local o ya hay 4 publicadas.
Future<OneTimeSession?> publishOnce({
  required OneTimePage page,
  required Future<OneTimeReply> Function(Map<String, String> fields) onSubmit,
  Duration life = const Duration(minutes: 10),   // tope: 30 min
  int maxTries = 5,
});
```

Garantías, con su prueba en la batería de B7:

- Ruta de 128 bits al azar por publicación; cualquier otra ruta, método o
  ruta ya retirada contesta lo mismo (404 sin cuerpo), sin distinguir.
- Solo desde la red local (`lanOnly`) y con `Host` propio; el POST exige
  `Origin` de la misma dirección y el tipo de formulario.
- Un uso: el primer `done` retira la página. `retry` gasta uno de
  `maxTries`; agotados, se retira. Al caducar, se retira sola.
- Solo se aceptan los campos declarados, con su largo; lo demás se descarta.
  Un campo más largo que su tope se descarta ENTERO (no se recorta): a
  `onSubmit` le llega sin esa clave.
- Las páginas no llevan scripts (`default-src 'none'`): son un
  `<form method="post">` normal. Tras `retry(code, html)` el navegador recibe
  ese HTML (estado 422, mismas cabeceras que el GET) en la misma dirección;
  sin `html`, un JSON `{"ok":false,"e":code}` pensado para pruebas.
- `onSubmit` se atiende de uno en uno: un segundo envío mientras hay uno en
  curso recibe 403, sin llamar y sin gastar intento.
- Lo enviado no se escribe en registros ni en errores, ni vuelve en la
  respuesta; cabeceras `no-store`, `no-referrer` y CSP sin orígenes externos.
- Como mucho 4 páginas publicadas a la vez. No da pase ni sesión: no toca
  `HubSessions` ni las órdenes.

Quién se apoya: `GroupJoinPage` (`feat/grupos-pantallas`) se implementa con
`publishOnce` (`publish(texts, onRequest, life)` → arma el HTML con sus textos
y traduce campos ↔ `GroupJoinRequest`); `assistant_key_relay.dart` y el relevo
de Trakt/Drive se migran a lo mismo en el tramo de migración.

## Puerta cifrada (la de hoy, ampliada)

El mismo WebSocket del envío teléfono → TV, con su emparejamiento y sus pases
(`cast_receiver_server.dart`). Tres mensajes nuevos, aditivos: un aparato que
no los conoce no anuncia la capacidad `cmd` y nadie se los manda.

```
→ {"t":"cmd",        "box":{n,ct,m}}     claro: {v, dir:"c2s", n, m, a?}
← {"t":"cmd_result", "box":{n,ct,m}}     claro: {v, dir:"s2c", n, re, ok, e?, r?}
← {"t":"event",      "box":{n,ct,m}}     claro: {v, dir:"s2c", n, ev, d}
```

- **Caja**: AES-GCM con la clave de la sesión (HKDF del pase o del código con
  la sal de ESA conexión). Solo la abren los dos aparatos emparejados.
- **Sentido** (`dir`): una petición devuelta no pasa por respuesta.
- **Contador** (`n`): crece en cada mensaje de un sentido; uno repetido o
  anterior se descarta. En otra conexión la clave ya es otra.
- **Versión** (`v`): a una mayor que la propia se contesta `version`.
- **Freno**: 20 órdenes por segundo y 300 por minuto por conexión → `rate`.
- Lo que no abre la caja se contesta `{"t":"error","e":"cmd"}` y no llega a la
  app; sin emparejar, `not_paired`.

Pruebas: `test/services/cast/handoff/` (protocolo, y dos aparatos en 127.0.0.1
con suplantación, repetición, reflejo, impostor, versiones y reintentos) y
`test/services/commands/`.

### Límite conocido, heredado

El PRIMER emparejamiento deriva la clave de un código de 6 cifras: quien pueda
ponerse en medio de la red en ese instante puede adivinarlo sin conexión
(`cast_protocol.dart` lo dice). Después, los pases son de 256 bits y no tienen
ese problema. Cambiarlo es cambiar el emparejamiento publicado; queda anotado
para B3.

## Identidad del aparato: contrato con `feat/sincronia-aparatos`

- **Fuente única**: `DriveDevice.current()` → `{id, name}`. `id` es
  `UserPreferences.getCastDeviceId()`, el mismo que esta base ya manda en el
  saludo (`CastHello.deviceId` del que pide). `name` es el que el usuario puso
  en «Mis aparatos», o el modelo.
- **La red local la LEE, no la escribe**: la base recibe la identidad por
  `HubIdentity`; hoy la arma `handoffIdentity()` (`handoff_sheet.dart`) con el
  mismo id y el nombre del receptor. Al fusionar `feat/sincronia-aparatos`,
  `handoffIdentity()` pasa a ser `DriveDevice.current()` y
  `CastReceiverRuntime` anuncia ese mismo nombre. `cast_tv_name` queda como
  valor inicial de migración y deja de tener pantalla propia.
- **Lo que NO se unifica**: `tvId` (almacén seguro, `cast.tv.id`) sigue siendo
  el id con el que un receptor se anuncia y por el que los demás guardan su
  pase. Cambiarlo invalidaría los emparejados de la app publicada. El saludo
  del receptor añadirá el id único en un campo aparte (B3) para que «Mis
  aparatos» una las dos caras del mismo aparato.
- **Huella de lista**: una sola función, `castSourceKey(url, username)`
  (`cast_protocol_v2.dart`). `SyncSources.sourceKey` debe delegar en ella.
- **Listas sin dirección** (cargadas de un archivo): `castSourceKey` devuelve
  `''` y no hay forma de que otro aparato sepa que tiene «la misma lista», así
  que NO se envían ni se traen. No es un fallo mudo:
  `handoffBlockerOf(item)` (`handoff_host.dart`) devuelve
  `listWithoutSource` y la pantalla lo dice con su texto («Esta lista se añadió
  desde un archivo: para enviar a otro aparato, añádela por su dirección»). La
  sincronía por Drive conserva para ellas su huella antigua
  (`SyncSources.legacySourceKey`); la red local no la usa, a propósito: dos
  archivos con el mismo nombre no son la misma lista.
- **Restauración**: la identidad y los pases no viajan en la copia; tras
  restaurar se vuelve a conectar una vez.

## Frontera de archivos

**De la base (no tocar sin avisar):** `lib/services/commands/app_commands.dart`,
`lib/services/commands/areas/handoff_commands.dart`, `lib/services/local_hub/**`,
`lib/services/cast/{cast_receiver_server,cast_sender_channel,cast_handoff,handoff_client,cast_protocol,cast_protocol_v2,tv_receiver_service}.dart`,
`lib/widgets/cast/{cast_receiver_runtime,handoff_host}.dart`,
`test/services/{commands,local_hub}/**`, `test/services/cast/handoff/**`, este
documento.

**De las caras:**

| Autor | Archivos | Consume |
|---|---|---|
| App del móvil | `lib/screens/companion/**`, `lib/controllers/companion_*.dart` | `HubClient`, `PhoneSenderService.discover()` |
| Página web | `assets/companion/**`, `lib/l10n/src/companero/**` | `/api/v1` (B6) |
| Pantallas de TV | `lib/widgets/cast/handoff_sheet.dart`, `lib/controllers/handoff_controller.dart`, `lib/widgets/cast/cast_settings_section.dart`, `lib/l10n/src/enviar/**`, entradas en fichas y reproductor, `lib/screens/devices/**` | `HubClient` + extensión del relevo |
| Cualquier área | `lib/services/commands/areas/<área>_commands.dart` | `AppCommands.register` |

Lo que hay hoy en los archivos de «pantallas de TV» es un borrador que
funciona, sin cerrar: sus textos y su forma los decide su autor con el alcance
de producción (`estado/ideas/entre-tv-produccion.md`).

### Sin dirección privada (CGNAT, IP pública, solo IPv6, Wi-Fi Direct)

Los servidores hacia la red no abren. Lo que se ve: «Configurar con el
teléfono», el informe por enlace y la copia por enlace dicen que se conecte el
aparato a la red de casa; Drive dice «Esta red no permite conectar aparatos
entre sí…» (antes culpaba a Google); Trakt no necesita aviso: su QR lleva
entonces la dirección de Trakt directamente. El rango de CGNAT no se admite: el
filtro de quién es «de casa» (`lan_guard`) no mira la interfaz, y un vecino
de CGNAT del operador lo pasaría.
