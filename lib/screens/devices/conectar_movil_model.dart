// Lo que la pantalla «Conectar el móvil» necesita saber y poder hacer, sobre
// el receptor de esta TV (CastReceiverRuntime), el registro de pases de la
// base (HubSessions) y la puerta de los navegadores (LocalHub). La pantalla
// solo pinta esto; las pruebas ponen uno de mentira.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/commands/app_commands.dart';
import '../../services/local_hub/hub_sessions.dart';
import '../../widgets/cast/cast_receiver_runtime.dart';

/// En qué punto está la pantalla.
enum ConectarMovilState {
  /// «Conectar el móvil» apagado (así nace).
  off,

  /// Encendido, pero esta TV tiene apagado «Recibir desde el teléfono».
  needsReceive,

  /// Arrancando: aún no hay código.
  starting,

  /// Sin wifi: nadie puede llegar a esta TV.
  noWifi,

  /// Con código en pantalla, esperando al teléfono.
  ready,
}

/// La invitación para un navegador: lo que lleva el QR, el código de quien no
/// escanea y hasta cuándo vale.
typedef PhoneInvite = ({Uri uri, String code, DateTime expires});

abstract class ConectarMovilModel implements Listenable {
  /// El interruptor «Conectar el móvil».
  bool get on;
  Future<void> setOn(bool on);

  ConectarMovilState get state;

  /// Enciende «Recibir desde el teléfono».
  Future<void> enableReceiving();

  /// Vuelve a intentar escuchar en la wifi.
  Future<void> retry();

  /// El código de 6 cifras que se escribe en la app del teléfono ('' si no
  /// hay).
  String get code;

  /// Esta app trae la página del navegador: se puede ofrecer su interruptor.
  bool get webAvailable;

  /// «Sin la app, con el navegador».
  bool get webOn;
  Future<void> setWebOn(bool on);

  /// La invitación vigente para un navegador, o null (apagado, sin wifi o aún
  /// pidiéndola). Se renueva sola al caducar o al usarse.
  PhoneInvite? get invite;

  /// Cómo se llama esta TV en la lista del teléfono.
  String get tvName;

  /// Los pases vigentes, del último usado al más antiguo.
  List<HubSession> get sessions;

  /// Ese pase tiene ahora mismo una conexión abierta.
  bool isConnected(HubSession session);

  /// «Olvidar»: el pase deja de valer y su conexión se corta en el acto.
  Future<void> forget(HubSession session);
  Future<void> forgetAll();

  /// Lo que puede hacer ese pase ([HubPermission]); vale desde la siguiente
  /// orden.
  void setAllowed(HubSession session, Set<String> allowed);

  /// Esta instalación viene de restaurar una copia y aún no se ha conectado
  /// nada: los pases no viajan.
  bool get restored;
}

/// Es una tele (u otro aparato con la app que se anuncia como tal), no un
/// teléfono: su sitio es «Mis aparatos».
bool isTvSession(HubSession s) => s.face == CommandFace.tv;

/// Dos pases del mismo aparato (un teléfono que volvió a conectarse con el
/// código deja otro pase). Solo para pintarlos juntos: nada se retira solo.
bool sameDevice(HubSession a, HubSession b) =>
    a.token == b.token ||
    (a.deviceId.isNotEmpty &&
        a.deviceId == b.deviceId &&
        a.role == b.role &&
        a.face == b.face);

/// Un pase por aparato (el primero de [sessions] que lo nombra), en su orden.
List<HubSession> onePerDevice(List<HubSession> sessions) {
  final out = <HubSession>[];
  for (final s in sessions) {
    if (!out.any((o) => sameDevice(o, s))) out.add(s);
  }
  return out;
}

/// Lo que puede un pase: sin lista, todo.
Set<String> allowedOf(HubSession s) => s.allowed ?? HubPermission.all;

/// El de verdad.
class RuntimeConectarMovil extends ChangeNotifier
    implements ConectarMovilModel {
  RuntimeConectarMovil([CastReceiverRuntime? runtime])
      : _runtime = runtime ?? CastReceiverRuntime.instance {
    _runtime.addListener(_changed);
    unawaited(_load());
    // El código cambia sin que el receptor avise, y la invitación caduca: se
    // mira cada segundo.
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_runtime.pin != _code) _changed();
      final invite = _invite;
      if (invite != null && !DateTime.now().isBefore(invite.expires)) {
        unawaited(_refreshInvite(force: true));
      }
    });
  }

  static const prefKey = 'companion_control';
  static const webPrefKey = 'companion_web';

  /// El camino del navegador (QR → página → esta TV) aún no se ha validado
  /// de extremo a extremo en un aparato: hasta entonces su interruptor y el
  /// QR no se ofrecen, aunque la página ya viaje en la app.
  static bool webValidated = false;

  final CastReceiverRuntime _runtime;
  SharedPreferences? _prefs;
  Timer? _tick;
  String _code = '';
  PhoneInvite? _invite;
  bool _asking = false;
  bool _disposed = false;

  Future<void> _load() async {
    try {
      _prefs = await SharedPreferences.getInstance();
    } catch (_) {/* sin preferencias: apagado, como de fábrica */}
    _changed();
  }

  void _changed() {
    if (_disposed) return;
    _code = _runtime.pin;
    notifyListeners();
    unawaited(_refreshInvite());
  }

  bool get _wantsInvite =>
      webAvailable && webOn && state == ConectarMovilState.ready;

  /// Pide (o retira) la invitación según haga falta. La usada o caducada se
  /// sustituye por otra.
  Future<void> _refreshInvite({bool force = false}) async {
    if (_asking || _disposed) return;
    if (!_wantsInvite) {
      if (_invite != null) {
        _invite = null;
        _runtime.hub.closeInvite();
        notifyListeners();
      }
      return;
    }
    // Un navegador acaba de entrar con ella: ya no vale, hace falta otra.
    final used = _invite != null &&
        _runtime.sessions.all.any((s) =>
            s.role != CommandRole.device &&
            _invitedAt != null &&
            s.pairedAt.isAfter(_invitedAt!));
    if (_invite != null && !force && !used) return;
    _asking = true;
    try {
      final next = await _runtime.hub.invite();
      if (_disposed) return _runtime.hub.closeInvite();
      _invite = next;
      _invitedAt = DateTime.now();
      notifyListeners();
    } catch (_) {
      _invite = null;
    } finally {
      _asking = false;
    }
  }

  DateTime? _invitedAt;

  @override
  bool get on => _prefs?.getBool(prefKey) ?? false;

  @override
  Future<void> setOn(bool on) async {
    final prefs = _prefs ??= await SharedPreferences.getInstance();
    await prefs.setBool(prefKey, on);
    _changed();
    // El receptor lee el interruptor en cada uso: no hay nada que reiniciar.
    // Solo se arranca si aún no lo estaba.
    if (on && _runtime.enabled) unawaited(_runtime.ensureStarted());
  }

  @override
  // Solo si la puerta ya sirve la página del navegador (la registra la cara
  // web al arrancar): sin ella el QR llevaría a una página que no existe.
  bool get webAvailable => webValidated && _runtime.hub.gate.pages != null;

  @override
  bool get webOn => _prefs?.getBool(webPrefKey) ?? false;

  @override
  Future<void> setWebOn(bool on) async {
    final prefs = _prefs ??= await SharedPreferences.getInstance();
    await prefs.setBool(webPrefKey, on);
    unawaited(_runtime.hub.sync());
    _changed();
  }

  @override
  PhoneInvite? get invite => _wantsInvite ? _invite : null;

  @override
  ConectarMovilState get state {
    if (!on) return ConectarMovilState.off;
    if (!_runtime.enabled) return ConectarMovilState.needsReceive;
    if (_runtime.starting) return ConectarMovilState.starting;
    final listening = _runtime.status != ReceiverStatus.error &&
        _runtime.address.isNotEmpty;
    if (!listening) return ConectarMovilState.noWifi;
    return _runtime.pin.isEmpty
        ? ConectarMovilState.starting
        : ConectarMovilState.ready;
  }

  @override
  Future<void> enableReceiving() => _runtime.setEnabled(true);

  @override
  Future<void> retry() async {
    if (!_runtime.starting) await _runtime.ensureStarted();
  }

  @override
  String get code => _runtime.pin;

  @override
  String get tvName => _runtime.deviceName;

  @override
  List<HubSession> get sessions => [..._runtime.sessions.all]
    ..sort((a, b) => b.lastUsedAt.compareTo(a.lastUsedAt));

  @override
  bool isConnected(HubSession session) => _runtime.isConnected(session);

  @override
  Future<void> forget(HubSession session) => _runtime.forget(session);

  @override
  Future<void> forgetAll() => _runtime.forgetAll();

  @override
  void setAllowed(HubSession session, Set<String> allowed) {
    _runtime.sessions.setAllowed(session.id, allowed);
    _changed();
  }

  @override
  bool get restored =>
      (_prefs?.getInt('backup_restored_at') ?? 0) > 0 &&
      _runtime.sessions.isEmpty;

  @override
  void dispose() {
    _disposed = true;
    _tick?.cancel();
    _runtime.removeListener(_changed);
    if (_invite != null) _runtime.hub.closeInvite();
    super.dispose();
  }
}
