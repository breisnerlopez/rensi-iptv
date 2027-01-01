// Registro de órdenes del «servicio de control»: la única lista de cosas que
// se le pueden pedir a esta app desde fuera (otra TV, la app del móvil, la
// página del navegador, el asistente). Cada orden dice quién puede usarla; la
// puerta por la que llega (cifrada o HTTP) solo transporta.
//
// La TV resuelve; quien pide solo nombra. Una orden devuelve datos y códigos,
// nunca frases ni direcciones del proveedor.
//
// Dart puro (sin Flutter). Contrato: docs/dev/servicio-de-control.md
import 'dart:async';

import '../local_hub/hub_events.dart';
import 'tv_only_prompts.dart';

/// Quién pide. No es una escala: cada orden enumera los papeles que admite.
enum CommandRole {
  /// El propio aparato (mando, pruebas).
  owner,

  /// Otro aparato con la app, emparejado por el canal cifrado (TV o móvil).
  device,

  /// Un navegador emparejado por la página del QR (HTTP sin cifrar).
  web,

  /// Una visita: pase corto, sin historial.
  guest,

  /// El asistente.
  assistant;

  static CommandRole? parse(String s) {
    for (final r in values) {
      if (r.name == s) return r;
    }
    return null;
  }
}

/// Por qué cara llega.
enum CommandFace { local, tv, app, web, mcp }

/// Papeles habituales, para no repetirlos en cada orden.
abstract final class CommandRoles {
  /// Solo aparatos con la app, por el canal cifrado.
  static const devices = {CommandRole.owner, CommandRole.device};

  /// Cualquiera con pase, salvo las visitas.
  static const members = {
    CommandRole.owner,
    CommandRole.device,
    CommandRole.web,
    CommandRole.assistant,
  };
  static const everyone = {...members, CommandRole.guest};
}

/// Códigos de error comunes a todas las órdenes (cada área añade los suyos).
abstract final class CommandError {
  /// No existe esa orden (o esta versión no la tiene).
  static const unknown = 'unknown';

  /// El papel de quien pide no puede.
  static const forbidden = 'forbidden';

  /// Argumentos que no cuadran con lo declarado.
  static const bad = 'bad';

  /// Demasiadas peticiones.
  static const rate = 'rate';

  /// La app está cerrada con PIN.
  static const locked = 'locked';

  /// La función está apagada en Ajustes.
  static const off = 'off';
  /// La TV está con otra cosa (una pregunta en pantalla, otra apertura).
  static const busy = 'busy';
  static const failed = 'failed';
  static const timeout = 'timeout';

  /// El otro aparato no contesta (solo lo pone quien llama).
  static const unreachable = 'unreachable';
}

class CommandContext {
  const CommandContext({
    required this.role,
    this.face = CommandFace.local,
    this.deviceId = '',
    this.deviceName = '',
    this.urlKey,
    this.connection,
    this.send,
    this.allowed,
    this.refresh,
  });

  /// Lo que el dueño deja hacer a este pase (`HubPermission`). Null = todo lo
  /// de su papel.
  final Set<String>? allowed;

  /// Este mismo contexto como está AHORA (papel y permisos del pase releídos),
  /// o null si el pase ya no vale o su puerta se apagó. Lo usan los avisos,
  /// que duran más que una orden. Null = no cambia (pruebas, el dueño).
  final CommandContext? Function()? refresh;

  /// El pase permite [permission] (o no tiene lista: todo lo de su papel).
  bool can(String permission) => allowed?.contains(permission) ?? true;

  final CommandRole role;
  final CommandFace face;
  final String deviceId;
  final String deviceName;

  /// Huella de una dirección con la clave de la conexión cifrada por la que
  /// llega la orden. Null por una puerta sin cifrar: ahí no hay huellas.
  final String Function(String url)? urlKey;

  /// La conexión por la que llega, si se queda abierta: identifica al
  /// suscrito a los avisos. Null en una petición suelta.
  final Object? connection;

  /// Cómo mandarle un aviso por esa conexión (ya autenticado por su puerta).
  final Future<void> Function(String event, Map<String, dynamic> data)? send;

  static const local = CommandContext(role: CommandRole.owner);
}

class CommandResult {
  const CommandResult.ok([this.data = const {}]) : error = null;
  const CommandResult.error(String this.error, [this.data = const {}]);

  final String? error;
  final Map<String, dynamic> data;
  bool get ok => error == null;

  /// Como viaja: `{ok, r}` o `{ok: false, e}`.
  Map<String, dynamic> toJson() => {
        'ok': ok,
        if (!ok) 'e': error,
        if (data.isNotEmpty) 'r': data,
      };

  factory CommandResult.fromJson(Map<String, dynamic> j) {
    final r = j['r'];
    final data =
        r is Map ? Map<String, dynamic>.from(r) : const <String, dynamic>{};
    if (j['ok'] == true) return CommandResult.ok(data);
    final e = j['e'];
    return CommandResult.error(
        e is String && e.isNotEmpty ? e : CommandError.failed, data);
  }
}

/// Tipo de un argumento, lo justo para rechazar lo que no cuadra y para que el
/// asistente genere su esquema.
enum ArgType { string, integer, boolean, map, list }

class CommandArg {
  const CommandArg(this.type, {this.required = false, this.max = 4096});
  final ArgType type;
  final bool required;

  /// Longitud máxima (texto, lista) o número de claves (mapa).
  final int max;

  bool accepts(Object? v) => switch (type) {
        ArgType.string => v is String && v.length <= max,
        ArgType.integer => v is int || v is double && v == v.roundToDouble(),
        ArgType.boolean => v is bool,
        ArgType.map => v is Map && v.length <= max,
        ArgType.list => v is List && v.length <= max,
      };
}

typedef CommandRun = FutureOr<CommandResult> Function(
    CommandContext context, Map<String, dynamic> args);

class AppCommand {
  const AppCommand({
    required this.name,
    required this.roles,
    required this.run,
    this.mutates = true,
    this.args = const {},
    this.enabled,
    this.permission,
    this.yieldsToPrompts = false,
  });

  /// Permiso del pase que hace falta (`HubPermission`). Null = basta el papel.
  final String? permission;

  /// Maneja la pantalla (teclas, texto): mientras haya una pregunta que solo
  /// se contesta delante de la TV ([TvOnlyPrompts]) contesta `busy`.
  final bool yieldsToPrompts;

  /// `área.verbo`, estable: forma parte del contrato.
  final String name;

  /// Quién puede usarla. Vacío no se admite: una orden sin dueño es un agujero.
  final Set<CommandRole> roles;

  /// Cambia algo (reproduce, escribe) o solo lee.
  final bool mutates;
  final Map<String, CommandArg> args;

  /// Interruptor de Ajustes del que depende. false → [CommandError.off].
  final bool Function()? enabled;
  final CommandRun run;
}

/// Las órdenes de un área, para apuntarlas de una vez al arrancar.
class CommandArea {
  const CommandArea(this.names, this.build);
  final List<String> names;
  final List<AppCommand> Function() build;
}

class AppCommands {
  AppCommands();

  /// El registro de la app. Las pruebas crean el suyo.
  static final AppCommands instance = AppCommands();

  final Map<String, AppCommand> _all = {};

  /// Por dónde avisa un área a quien está suscrito
  /// (`events.publish(HubTopic.text, (c) => {...})`). Lo pone quien sirve las
  /// puertas; sin nadie sirviendo, publicar no hace nada.
  HubEvents get events => _events;
  set events(HubEvents value) {
    _events = value
      ..locked = _locked
      ..leaks = leaks;
  }

  late HubEvents _events = HubEvents()..leaks = leaks;

  /// La app está cerrada con PIN: nadie de fuera pide nada ni recibe avisos
  /// ([CommandError.locked]). Lo pone quien arranca el servicio.
  Future<bool> Function()? get locked => _locked;
  set locked(Future<bool> Function()? value) {
    _locked = value;
    events.locked = value;
  }

  Future<bool> Function()? _locked;

  /// Cosas que no pueden salir por ninguna puerta, pase lo que pase: usuario,
  /// clave y servidor de las listas. Lo pone quien arranca el servicio. Una
  /// respuesta o un aviso que las contenga no se envía.
  Iterable<String> Function()? get secrets => _secrets;
  set secrets(Iterable<String> Function()? value) {
    _secrets = value;
    events.leaks = leaks;
  }

  Iterable<String> Function()? _secrets;

  /// Sitios de los que SÍ puede salir una dirección (carátulas).
  static const publicHosts = {'image.tmdb.org'};

  /// Valores del propio protocolo: un usuario que se llame así no puede
  /// tumbar todas las órdenes.
  static const _protocolWords = {
    'live', 'vod', 'series', 'movie', 'playing', 'opening', 'opened', //
    'true', 'false', 'null',
  };

  static final _withScheme = RegExp(r'[a-z][a-z0-9+.\-]*://[^\s"<>]*');
  // Sin esquema: `//host/…`, `host.tld/…`, `host:puerto/…`.
  static final _bare = RegExp(r'(^|[\s"(=,])//[^\s"<>/]+'
      r'|[a-z0-9\-]+(\.[a-z0-9\-]+)+(:\d{1,5})?/'
      r'|[a-z0-9.\-]*[a-z][a-z0-9.\-]*:\d{2,5}/');
  static final _splitter = RegExp(r'[/\\:?&=@;,\s]+');
  static final _space = RegExp(r'\s+');
  static final _keyValue = RegExp(r'[a-z0-9_.\-]+=[^\s&=]+');
  static final _userAtHost = RegExp(r'[^\s@/]+@[a-z0-9.\-]+');
  static final _file = RegExp(r'[/\\][^/\\]+\.[a-z0-9]{2,5}$');

  /// [token] (sin espacios) tiene forma de dirección, ruta o consulta: un
  /// host, tres trozos o más separados por barras, un archivo tras una barra,
  /// `clave=valor` o `usuario@host`.
  static bool _addressLike(String token) =>
      _bare.hasMatch(token) ||
      RegExp(r'[/\\]').allMatches(token).length >= 2 ||
      _file.hasMatch(token) ||
      _keyValue.hasMatch(token) ||
      _userAtHost.hasMatch(token);

  /// [data] lleva algo que no debe salir. Mira cada texto de los VALORES
  /// (no las claves ni los números), sin distinguir mayúsculas y también
  /// descodificado (`%2F`):
  /// - cualquier dirección con esquema que no sea de [publicHosts];
  /// - un secreto apuntado que sea el valor entero;
  /// - un secreto dentro de algo con forma de dirección o de ruta.
  /// Un título que contiene el nombre de usuario como palabra suelta no es
  /// una fuga.
  bool leaks(Map<String, dynamic> data) {
    if (data.isEmpty) return false;
    final secrets = <String>{
      for (final s in _secrets?.call() ?? const <String>[])
        if (s.trim().isNotEmpty) s.trim().toLowerCase()
    };
    var nodes = 0;
    bool text(String raw, {bool key = false}) {
      final forms = <String>{raw.toLowerCase()};
      var current = raw;
      for (var i = 0; i < 3 && current.contains('%'); i++) {
        try {
          current = Uri.decodeComponent(current);
        } catch (_) {
          break; // un % suelto: no es una dirección codificada
        }
        forms.add(current.toLowerCase());
      }
      for (final form in forms) {
        for (final m in _withScheme.allMatches(form)) {
          final uri = Uri.tryParse(m.group(0)!);
          if (uri == null ||
              uri.scheme != 'https' ||
              !publicHosts.contains(uri.host) ||
              uri.userInfo.isNotEmpty ||
              uri.hasPort) {
            return true;
          }
        }
        final whole = form.trim();
        if (secrets.contains(whole) &&
            !_protocolWords.contains(whole) &&
            (!key || whole.length >= 6)) {
          return true;
        }
        // Con forma de dirección o de ruta DE VERDAD (no un título con una
        // barra suelta): cada trozo pegado se compara entero.
        for (final token in form.split(_space)) {
          if (!_addressLike(token)) continue;
          final parts = token.split(_splitter).toSet();
          if (secrets.any((s) =>
              parts.contains(s) || (s.length >= 6 && token.contains(s)))) {
            return true;
          }
        }
      }
      return false;
    }

    bool walk(Object? node) {
      if (++nodes > 5000) return true; // demasiado para mirarlo: no sale
      return switch (node) {
        final String s => text(s),
        // Las claves también, pero una clave corta que coincide con un usuario
        // (`john: 1`) no es una fuga: solo secretos largos o con forma de ruta.
        final Map m => m.values.any(walk) ||
            m.keys.any((k) => k is String && text(k, key: true)),
        final Iterable l => l.any(walk),
        null || num() || bool() => false,
        _ => true, // lo que no es JSON no sale
      };
    }

    return walk(data);
  }

  /// Apunta (o vuelve a apuntar) las órdenes de un área entera.
  void install(CommandArea area) {
    unregister(area.names);
    registerAll(area.build());
  }

  /// Apunta [command]. Repetir un nombre o no decir quién puede usarla es un
  /// error de programación, y se ve al arrancar.
  void register(AppCommand command) {
    if (command.roles.isEmpty) {
      throw ArgumentError(
          'la orden «${command.name}» no dice quién puede usarla');
    }
    if (!RegExp(r'^[a-z]+(\.[a-z_]+)+$').hasMatch(command.name)) {
      throw ArgumentError('nombre de orden no válido: «${command.name}»');
    }
    if (_all.containsKey(command.name)) {
      throw ArgumentError('la orden «${command.name}» ya existe');
    }
    _all[command.name] = command;
  }

  void registerAll(Iterable<AppCommand> commands) => commands.forEach(register);

  /// Quita las de un área (al apagar lo que las servía).
  void unregister(Iterable<String> names) => names.forEach(_all.remove);

  Iterable<AppCommand> get all => _all.values;

  /// Las que [role] puede usar ahora: lo que se le cuenta al conectar.
  List<String> namesFor(CommandRole role) => [
        for (final c in _all.values)
          if (c.roles.contains(role) && (c.enabled?.call() ?? true)) c.name
      ]..sort();

  /// Ejecuta [name] para [context]. No lanza: todo fallo es un código.
  Future<CommandResult> dispatch(
    CommandContext context,
    String name, [
    Map<String, dynamic> args = const {},
  ]) async {
    final command = _all[name];
    if (command == null) return const CommandResult.error(CommandError.unknown);
    if (!command.roles.contains(context.role)) {
      return const CommandResult.error(CommandError.forbidden);
    }
    final needs = command.permission, allowed = context.allowed;
    if (needs != null && allowed != null && !allowed.contains(needs)) {
      return const CommandResult.error(CommandError.forbidden);
    }
    if (!(command.enabled?.call() ?? true)) {
      return const CommandResult.error(CommandError.off);
    }
    for (final MapEntry(key: key, value: spec) in command.args.entries) {
      final v = args[key];
      if (v == null ? spec.required : !spec.accepts(v)) {
        return const CommandResult.error(CommandError.bad);
      }
    }
    try {
      if (context.role != CommandRole.owner &&
          await (_locked?.call() ?? Future.value(false))) {
        return const CommandResult.error(CommandError.locked);
      }
      if (command.yieldsToPrompts &&
          context.role != CommandRole.owner &&
          TvOnlyPrompts.active) {
        return const CommandResult.error(CommandError.busy);
      }
      final result = await command.run(context, args);
      // Última barrera: ninguna orden saca direcciones ni credenciales.
      if (context.role != CommandRole.owner && leaks(result.data)) {
        return const CommandResult.error(CommandError.failed);
      }
      return result;
    } catch (_) {
      return const CommandResult.error(CommandError.failed);
    }
  }
}
