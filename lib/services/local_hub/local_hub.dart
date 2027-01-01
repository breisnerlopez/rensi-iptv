// El servicio de control hacia los navegadores: junta el puerto (LanListener),
// la puerta HTTP (HubGate), los pases (HubSessions) y las órdenes
// (AppCommands). Solo escucha mientras hace falta: hay una invitación en
// pantalla, una página de un solo uso publicada o algún navegador con pase y
// el interruptor encendido.
import 'dart:async';
import 'dart:io';

import '../commands/app_commands.dart';
import 'hub_gate.dart';
import 'hub_sessions.dart';
import 'lan_listener.dart';

export 'hub_gate.dart'
    show HubInvite, OneTimePage, OneTimeReply, OneTimeSession;

class LocalHub {
  LocalHub({
    required AppCommands commands,
    required this.sessions,
    this.webEnabled,
    this.port = defaultPort,
    this.addresses,
    Future<bool> Function(HttpRequest request)? pages,
    DateTime Function()? now,
  }) : gate = HubGate(
            commands: commands,
            sessions: sessions,
            enabled: webEnabled,
            pages: pages,
            now: now);

  /// El de la app en marcha (lo pone quien arranca el receptor). Quien quiera
  /// publicar una página de un solo uso lo usa sin abrir puertos por su cuenta.
  static LocalHub? current;

  static const defaultPort = 48656;

  final HubSessions sessions;
  final HubGate gate;

  /// Interruptor de la página del navegador. No afecta a las páginas de un
  /// solo uso, que alguien publica a propósito.
  final bool Function()? webEnabled;
  final int port;

  /// Solo en pruebas: dónde escuchar (`[InternetAddress.loopbackIPv4]`).
  final List<InternetAddress>? addresses;

  LanListener? _lan;
  int _holds = 0;
  Future<void> _busy = Future.value();

  bool get listening => _lan != null;

  /// `http://<ip>:<puerto>` preferida, si escucha.
  Uri? get base => _lan?.bases().firstOrNull;

  bool get _wanted =>
      _holds > 0 ||
      ((webEnabled?.call() ?? false) &&
          sessions.all.any((s) =>
              s.role == CommandRole.web || s.role == CommandRole.guest));

  /// Abre o cierra el puerto según haga falta. Llamar al arrancar, al cambiar
  /// el interruptor y al olvidar un pase.
  Future<void> sync() => _busy = _busy.then((_) async {
        // Lo caducado deja de contar (y de tener el puerto abierto).
        sessions.prune();
        // Apagado: ni una orden más por los sockets que ya estaban abiertos.
        if (!(webEnabled?.call() ?? false)) gate.dropAll();
        if (_wanted && _lan == null) {
          // El puerto de siempre si está libre (los marcadores del navegador
          // siguen valiendo); si no, uno cualquiera.
          final lan = await LanListener.open(port: port, addresses: addresses) ??
              await LanListener.open(addresses: addresses);
          if (lan == null) return;
          lan.requests.listen(gate.handle, onError: (_) {});
          _lan = lan;
          _tick ??= Timer.periodic(const Duration(minutes: 5), (_) => sync());
        } else if (!_wanted && _lan != null) {
          final lan = _lan;
          _lan = null;
          _tick?.cancel();
          _tick = null;
          await lan?.close();
        }
      });

  Timer? _tick;

  void _release() {
    if (_holds > 0) _holds--;
    unawaited(sync());
  }

  /// Pone una invitación en pantalla y escucha mientras viva. Null si no hay
  /// red local o el interruptor está apagado. Llamar a [closeInvite] al salir.
  Future<({Uri uri, String code, DateTime expires})?> invite({
    CommandRole role = CommandRole.web,
    Duration life = const Duration(minutes: 5),
  }) async {
    if (!(webEnabled?.call() ?? false)) return null;
    if (!_inviting) {
      _inviting = true;
      _holds++;
    }
    await sync();
    final base = this.base;
    if (base == null) {
      closeInvite();
      return null;
    }
    final invite = gate.invite(role: role, life: life);
    return (uri: invite.uri(base), code: invite.code, expires: invite.expires);
  }

  bool _inviting = false;

  void closeInvite() {
    gate.cancelInvite();
    if (!_inviting) return;
    _inviting = false;
    _release();
  }

  /// Publica una página de un solo uso y escucha hasta que se cierre. Null si
  /// no hay red local o ya hay demasiadas.
  Future<OneTimeSession?> publishOnce({
    required OneTimePage page,
    required Future<OneTimeReply> Function(Map<String, String> fields) onSubmit,
    Duration life = const Duration(minutes: 10),
    int maxTries = 5,
  }) async {
    _holds++;
    await sync();
    final base = this.base;
    final session = base == null
        ? null
        : gate.publishOnce(
            base: base,
            page: page,
            onSubmit: onSubmit,
            life: life,
            maxTries: maxTries);
    if (session == null) {
      _release();
      return null;
    }
    // Aunque nadie la visite, al caducar se suelta el puerto.
    final timer = Timer(session.expires.difference(DateTime.now()) +
        const Duration(seconds: 1), session.close);
    unawaited(session.closed.then((_) {
      timer.cancel();
      _release();
    }));
    return session;
  }

  Future<void> stop() async {
    _holds = 0;
    _inviting = false;
    _tick?.cancel();
    _tick = null;
    await gate.close();
    await sync();
    final lan = _lan;
    _lan = null;
    await lan?.close();
  }
}
