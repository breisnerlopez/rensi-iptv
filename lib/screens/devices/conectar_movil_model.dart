// Lo que la pantalla «Conectar el móvil» necesita saber y poder hacer, sobre
// el receptor de esta TV (CastReceiverRuntime) y el registro de pases de la
// base (HubSessions). La pantalla solo pinta esto; las pruebas ponen uno de
// mentira.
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

abstract class ConectarMovilModel implements Listenable {
  /// El interruptor «Conectar el móvil».
  bool get on;
  Future<void> setOn(bool on);

  ConectarMovilState get state;

  /// Enciende «Recibir desde el teléfono».
  Future<void> enableReceiving();

  /// Vuelve a intentar escuchar en la wifi.
  Future<void> retry();

  /// El código de 6 cifras que hay que escribir en el teléfono ('' si no hay).
  String get code;

  /// Lo que lleva el QR, o null mientras esta app no tenga qué poner en él.
  Uri? get pairingUri;

  /// Cómo se llama esta TV en la lista del teléfono.
  String get tvName;

  /// Los pases vigentes, del último usado al más antiguo.
  List<HubSession> get sessions;

  /// «Olvidar»: el pase deja de valer y su conexión se corta en el acto.
  Future<void> forget(HubSession session);
  Future<void> forgetAll();

  /// Esta instalación viene de restaurar una copia y aún no se ha conectado
  /// nada: los pases no viajan.
  bool get restored;
}

/// Es una tele (u otro aparato con la app que se anuncia como tal), no un
/// teléfono: su sitio es «Mis aparatos».
bool isTvSession(HubSession s) => s.face == CommandFace.tv;

/// El de verdad.
class RuntimeConectarMovil extends ChangeNotifier
    implements ConectarMovilModel {
  RuntimeConectarMovil([CastReceiverRuntime? runtime])
      : _runtime = runtime ?? CastReceiverRuntime.instance {
    _runtime.addListener(_changed);
    unawaited(_load());
    // El código cambia sin que el receptor avise: se mira cada segundo.
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_runtime.pin != _code) _changed();
    });
  }

  static const prefKey = 'companion_control';

  final CastReceiverRuntime _runtime;
  SharedPreferences? _prefs;
  Timer? _tick;
  String _code = '';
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
  }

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
  Uri? get pairingUri => null; // llega con la puerta del navegador (B6)

  @override
  String get tvName => _runtime.deviceName;

  @override
  List<HubSession> get sessions => [..._runtime.sessions.all]
    ..sort((a, b) => b.lastSeen.compareTo(a.lastSeen));

  @override
  Future<void> forget(HubSession session) => _runtime.forget(session);

  @override
  Future<void> forgetAll() => _runtime.forgetAll();

  @override
  bool get restored =>
      (_prefs?.getInt('backup_restored_at') ?? 0) > 0 &&
      _runtime.sessions.isEmpty;

  @override
  void dispose() {
    _disposed = true;
    _tick?.cancel();
    _runtime.removeListener(_changed);
    super.dispose();
  }
}
