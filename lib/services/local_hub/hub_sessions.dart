// Registro de sesiones del servicio de control: quién tiene pase en este
// aparato, con qué papel y por qué cara entró. Una sola lista para la otra TV,
// la app del móvil, el navegador y las visitas; «Olvidar» la corta en el acto.
//
// Los pases no viajan en la copia de seguridad: tras restaurar se conecta otra
// vez. Dart puro; quien lo usa pone dónde se guarda.
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../cast/cast_protocol_v2.dart';
import '../commands/app_commands.dart';

/// Lo que el dueño deja hacer a un pase. Cada orden dice cuál necesita
/// (`AppCommand.permission`); un pase sin lista puede todo lo de su papel.
abstract final class HubPermission {
  /// Enviar algo a este aparato (`item.open`).
  static const send = 'send';

  /// Llevarse lo que se ve aquí (`player.now`, `player.release`).
  static const bring = 'bring';

  /// Manejar la reproducción y moverse por la app (cara app y página).
  static const control = 'control';

  static const all = {send, bring, control};

  /// Lo que conserva un pase emitido por una versión anterior.
  static const inherited = {send, bring};
}

/// Algo que pasó con un pase y que la pantalla puede contar.
class HubNotice {
  const HubNotice(this.kind, {this.id = '', this.name = ''});

  /// Se conectó un aparato con pase.
  static const connected = 'connected';

  /// Alguien está escribiendo el código de esta pantalla.
  static const typing = 'typing';

  /// Se olvidó un pase (a mano, por caducar o por tope).
  static const forgotten = 'forgotten';

  /// Un código incorrecto o un pase que ya no vale.
  static const refused = 'refused';

  final String kind;
  final String id;
  final String name;
}

class HubSession {
  const HubSession({
    required this.token,
    required this.pairedAt,
    this.name = '',
    this.deviceId = '',
    this.role = CommandRole.device,
    this.face = CommandFace.app,
    this.allowed,
    DateTime? lastSeen,
  }) : _lastSeen = lastSeen;

  /// Nombre estable del pase para la pantalla y para `forget`: sale del pase
  /// pero no lo revela.
  String get id =>
      sha256.convert(utf8.encode('hub-session:$token')).toString().substring(0, 16);

  /// Lo que puede ([HubPermission]). Null = todo lo de su papel.
  final Set<String>? allowed;

  /// Otro nombre de [lastSeen], como lo llaman las pantallas.
  DateTime get lastUsedAt => lastSeen;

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

  HubSession copyWith(
          {String? name,
          String? deviceId,
          DateTime? lastSeen,
          Set<String>? allowed}) =>
      HubSession(
        allowed: allowed ?? this.allowed,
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
        if (allowed != null) 'can': allowed!.toList()..sort(),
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
    final can = j['can'];
    return HubSession(
      // Lo que no se entiende no concede nada. Y un pase SIN lista es de una
      // versión anterior, cuando solo existía enviar: se queda con enviar y
      // traer, sin «manejar» hasta que el dueño se lo dé en la TV.
      allowed: can is List
          ? can.whereType<String>().where(HubPermission.all.contains).toSet()
          : (can == null ? HubPermission.inherited : const <String>{}),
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

  final _notices = StreamController<HubNotice>.broadcast();

  /// Lo que va pasando con los pases, para avisarlo en pantalla.
  Stream<HubNotice> get notices => _notices.stream;

  /// Lo apunta quien sirve las puertas (conexión, código en curso, rechazo).
  void notify(HubNotice notice) {
    if (!_notices.isClosed) _notices.add(notice);
  }

  HubSession? byId(String id) => _all.where((s) => s.id == id).firstOrNull;

  /// Cambia lo que puede el pase [id]. Vale desde la siguiente orden.
  bool setAllowed(String id, Set<String> allowed) {
    final at = _all.indexWhere((s) => s.id == id);
    if (at < 0) return false;
    _all[at] = _all[at]
        .copyWith(allowed: allowed.where(HubPermission.all.contains).toSet());
    onChanged?.call();
    return true;
  }

  /// «Olvidar», por [HubSession.id].
  bool forget(String id) {
    final s = byId(id);
    if (s == null) return false;
    revoke(s.token);
    return true;
  }

  void dispose() => _notices.close();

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
    Set<String>? allowed,
  }) {
    assert(role != CommandRole.owner, 'el dueño no entra por la red');
    final session = HubSession(
      // Siempre con su lista escrita: así un pase sin lista en el almacén solo
      // puede ser heredado.
      allowed: allowed ?? HubPermission.all,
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

  /// El otro aparato dijo quién es. El id lo declara él, así que no da
  /// derecho a nada: NO retira el pase de otro que diga el mismo (cualquier
  /// recién emparejado podría echar así a un aparato ajeno). El pase viejo de
  /// un aparato que vuelve a emparejarse solo se retira si demuestra que lo
  /// tenía ([retireOld]); si no (una app anterior), se queda hasta «Olvidar».
  void identify(String token, {required String name, required String deviceId}) {
    final i = _all.indexWhere((s) => s.token == token);
    if (i < 0) return;
    _all[i] = _all[i].copyWith(name: name, deviceId: deviceId, lastSeen: _now());
    onChanged?.call();
  }

  /// Intentos de [retireOld] por pase: la prueba no se puede probar a ciegas.
  static const maxRetireTries = 3;
  final _retireTries = <String, int>{};

  /// Quien entró con el pase [current] demuestra con [proof]
  /// (`passRetireProof`) que tenía otro pase de esta lista: ese se retira.
  /// Así un aparato que vuelve a emparejarse no deja dos entradas. Solo entre
  /// pases del mismo papel, y nunca el propio. true si retiró alguno.
  bool retireOld(String current, String proof) {
    final mine = find(current);
    if (mine == null || proof.isEmpty || proof.length > 64) return false;
    final tries = (_retireTries[current] ?? 0) + 1;
    if (tries > maxRetireTries) return false;
    _retireTries[current] = tries;
    final given = utf8.encode(proof);
    HubSession? old;
    // Todos, sin cortar al acertar: el tiempo no dice cuál era.
    for (final s in _all) {
      if (s.token == current || s.role != mine.role) continue;
      final want = utf8.encode(passRetireProof(s.token, current));
      var diff = want.length ^ given.length;
      for (var i = 0; i < want.length && i < given.length; i++) {
        diff |= want[i] ^ given[i];
      }
      if (diff == 0) old ??= s;
    }
    if (old == null) return false;
    _drop(old);
    onChanged?.call();
    return true;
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
    _retireTries.remove(s.token);
    notify(HubNotice(HubNotice.forgotten, id: s.id, name: s.name));
    onRevoked?.call(s.token);
  }
}
