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
| B3 | Registro de sesiones: papel, cara, permisos, caducidad | pendiente |
| B4 | Suscripción «player» común (reproductor local) | pendiente |
| B5 | `LanListener`: una sola pieza abre puertos; guarda de `HttpServer.bind` | pendiente |
| B6 | Puerta HTTP versionada para el navegador | pendiente |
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
