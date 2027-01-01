// Registro de sesiones del servicio de control: quién tiene pase en este
// aparato, con qué papel y por qué cara entró. Una sola lista para la otra TV,
// la app del móvil, el navegador y las visitas; «Olvidar» la corta en el acto.
//
// Los pases no viajan en la copia de seguridad: tras restaurar se conecta otra
// vez. Dart puro; quien lo usa pone dónde se guarda.
import '../cast/cast_protocol_v2.dart';
import '../commands/app_commands.dart';

class HubSession {
  const HubSession({
    required this.token,
    required this.pairedAt,
    this.name = '',
    this.deviceId = '',
    this.role = CommandRole.device,
    this.face = CommandFace.app,
    DateTime? lastSeen,
  }) : _lastSeen = lastSeen;

  /// El pase: secreto de 256 bits que emite este aparato al emparejar.
  final String token;
  final DateTime pairedAt;
  final String name;

  /// Identidad única del otro aparato (la de «Mis aparatos»), si la dijo.
  final String deviceId;
  final CommandRole role;
  final CommandFace face;
  final DateTime? _lastSeen;
  DateTime get lastSeen => _lastSeen ?? pairedAt;

  HubSession copyWith({String? name, String? deviceId, DateTime? lastSeen}) =>
      HubSession(
        token: token,
        pairedAt: pairedAt,
        name: name ?? this.name,
        deviceId: deviceId ?? this.deviceId,
        role: role,
        face: face,
        lastSeen: lastSeen ?? _lastSeen,
      );

  /// Los campos `t`, `iat`, `name` y `did` son los de siempre: una lista
  /// guardada por una versión anterior se lee igual, como aparatos con la app.
  Map<String, dynamic> toJson() => {
        't': token,
        'iat': pairedAt.millisecondsSinceEpoch,
        if (name.isNotEmpty) 'name': name,
        if (deviceId.isNotEmpty) 'did': deviceId,
        if (role != CommandRole.device) 'role': role.name,
        if (face != CommandFace.app) 'face': face.name,
        if (_lastSeen != null) 'seen': _lastSeen.millisecondsSinceEpoch,
      };

  static HubSession? fromJson(Map<String, dynamic> j) {
    final t = wireString(j['t']);
    if (t.isEmpty) return null;
    final seen = wireIntOrNull(j['seen']);
    // Un papel que esta versión no conoce no se asciende a nada: no entra.
    final rawRole = wireString(j['role']);
    final role = rawRole.isEmpty ? CommandRole.device : CommandRole.parse(rawRole);
    if (role == null || role == CommandRole.owner) return null;
    final rawFace = wireString(j['face']);
    return HubSession(
      token: t,
      pairedAt: DateTime.fromMillisecondsSinceEpoch(wireInt(j['iat'])),
      name: wireString(j['name']),
      deviceId: wireString(j['did']),
      role: role,
      face: CommandFace.values.where((f) => f.name == rawFace).firstOrNull ??
          CommandFace.app,
      lastSeen:
          seen == null ? null : DateTime.fromMillisecondsSinceEpoch(seen),
    );
  }
}

class HubSessions {
  HubSessions({
    this.onChanged,
    this.onRevoked,
    DateTime Function()? now,
    this.maxLight = 6,
    this.webIdle = const Duration(days: 30),
    this.guestLife = const Duration(hours: 12),
  }) : _now = now ?? DateTime.now;

  /// Hay que guardar la lista.
  final void Function()? onChanged;

  /// Un pase dejó de valer: quien tenga su conexión abierta la corta.
  final void Function(String token)? onRevoked;
  final DateTime Function() _now;

  /// Cuántos pases de navegador y de visita se guardan a la vez. Los de
  /// aparatos con la app no tienen tope ni caducan: duran hasta «Olvidar».
  final int maxLight;

  /// Un navegador que no vuelve en este tiempo tiene que escanear otra vez.
  final Duration webIdle;

  /// Lo que dura el pase de una visita, la use o no.
  final Duration guestLife;

  final List<HubSession> _all = [];

  List<HubSession> get all => List.unmodifiable(_all);
  bool get isEmpty => _all.isEmpty;
  Iterable<String> get tokens => _all.map((s) => s.token);

  HubSession? find(String token) =>
      _all.where((s) => s.token == token).firstOrNull;

  bool _light(HubSession s) =>
      s.role == CommandRole.web || s.role == CommandRole.guest;

  bool _expired(HubSession s, DateTime now) => switch (s.role) {
        CommandRole.guest => now.difference(s.pairedAt) > guestLife,
        CommandRole.web => now.difference(s.lastSeen) > webIdle,
        _ => false,
      };

  /// Sustituye la lista por lo leído del almacén, sin lo ya caducado.
  void load(Iterable<HubSession> saved) {
    _all
      ..clear()
      ..addAll(saved);
    prune(notify: false);
  }

  /// Apunta un pase recién emitido. Si no caben más pases ligeros, sale el que
  /// lleva más tiempo sin usarse.
  HubSession add(
    String token, {
    CommandRole role = CommandRole.device,
    CommandFace face = CommandFace.app,
    String name = '',
    String deviceId = '',
  }) {
    assert(role != CommandRole.owner, 'el dueño no entra por la red');
    final session = HubSession(
      token: token,
      pairedAt: _now(),
      name: name,
      deviceId: deviceId,
      role: role,
      face: face,
    );
    _all.add(session);
    final light = _all.where(_light).toList()
      ..sort((a, b) => a.lastSeen.compareTo(b.lastSeen));
    for (final old
        in light.take((light.length - maxLight).clamp(0, light.length))) {
      _drop(old);
    }
    onChanged?.call();
    return session;
  }

  /// El otro aparato dijo quién es. Si ya tenía otro pase (volvió a
  /// emparejarse), el anterior se retira; solo al estrenar este, porque el id
  /// lo declara él y uno ya conocido podría dar el de otro para echarlo.
  void identify(String token, {required String name, required String deviceId}) {
    final at = _all.indexWhere((s) => s.token == token);
    if (at < 0) return;
    final current = _all[at];
    if (current.deviceId.isEmpty && deviceId.isNotEmpty) {
      for (final other in _all
          .where((s) => s.token != token && s.deviceId == deviceId)
          .toList()) {
        _drop(other);
      }
    }
    final i = _all.indexWhere((s) => s.token == token);
    _all[i] = current.copyWith(name: name, deviceId: deviceId, lastSeen: _now());
    onChanged?.call();
  }

  /// El pase se acaba de usar. false si ya no vale (caducó o se olvidó).
  bool touch(String token) {
    final at = _all.indexWhere((s) => s.token == token);
    if (at < 0) return false;
    final now = _now();
    if (_expired(_all[at], now)) {
      _drop(_all[at]);
      onChanged?.call();
      return false;
    }
    // Sin escribir en disco por cada orden: basta con la hora.
    if (now.difference(_all[at].lastSeen) > const Duration(hours: 1)) {
      _all[at] = _all[at].copyWith(lastSeen: now);
      onChanged?.call();
    }
    return true;
  }

  /// «Olvidar este aparato».
  void revoke(String token) {
    final s = find(token);
    if (s == null) return;
    _drop(s);
    onChanged?.call();
  }

  void revokeAll() {
    for (final s in _all.toList()) {
      _drop(s);
    }
    onChanged?.call();
  }

  /// Retira lo caducado. Devuelve cuántos.
  int prune({bool notify = true}) {
    final now = _now();
    final gone = _all.where((s) => _expired(s, now)).toList();
    for (final s in gone) {
      _drop(s);
    }
    if (gone.isNotEmpty && notify) onChanged?.call();
    return gone.length;
  }

  void _drop(HubSession s) {
    _all.remove(s);
    onRevoked?.call(s.token);
  }
}
