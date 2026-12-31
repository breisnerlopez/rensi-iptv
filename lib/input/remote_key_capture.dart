import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/input/remote_key.dart';
import 'package:rensi_iptv/input/remote_key_table.dart';

/// Lo que Android sabe del aparato y de su mando.
class RemoteDeviceInfo {
  const RemoteDeviceInfo({
    this.model = '',
    this.remotes = const [],
    this.declared = const {},
  });

  final String model;

  /// Nombres de los dispositivos de entrada con cruceta.
  final List<String> remotes;

  /// Códigos que algún mando conectado declara poder enviar. Que lo declare no
  /// garantiza que el sistema lo entregue.
  final Set<int> declared;
}

/// Canal con `RemoteKeyChannel.kt`. Sin lado nativo (tests, escritorio) todo
/// responde vacío y la captura usa los eventos de Flutter.
class RemoteKeyPlatform {
  RemoteKeyPlatform._() {
    channel.setMethodCallHandler(_handle);
  }
  static final RemoteKeyPlatform instance = RemoteKeyPlatform._();

  static const channel = MethodChannel('info.breisner.rensi.iptv/rawkeys');

  void Function(RawKeyPress press)? onKey;

  Future<RemoteDeviceInfo> deviceInfo() async {
    try {
      final m = await channel.invokeMapMethod<String, Object?>('deviceInfo', {
        'codes': [
          for (final k in RemoteKeys.known)
            if (k.code != null) k.code,
        ],
      });
      if (m == null) return const RemoteDeviceInfo();
      return RemoteDeviceInfo(
        model: '${m['model'] ?? ''}',
        remotes: [for (final r in (m['remotes'] as List? ?? const [])) '$r'],
        declared: {
          for (final c in (m['declared'] as List? ?? const []))
            if (c is int) c,
        },
      );
    } catch (_) {
      return const RemoteDeviceInfo();
    }
  }

  /// Pide al lado nativo que cuente cada tecla. False si no lo hay.
  Future<bool> setActive(bool active) async {
    try {
      return await channel.invokeMethod<bool>('setActive', active) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Baliza `RENSI_KEYS` en logcat, para recogerla por adb.
  Future<void> log(String line) async {
    try {
      await channel.invokeMethod<void>('log', line);
    } catch (_) {
      debugPrint('RENSI_KEYS $line');
    }
  }

  Future<Object?> _handle(MethodCall call) async {
    final a = call.arguments;
    if (call.method != 'onKey' || a is! Map) return null;
    final code = a['keyCode'], scan = a['scanCode'];
    if (code is! int || scan is! int) return null;
    onKey?.call(RawKeyPress(
      key: RemoteKey.fromAndroid(code, scan),
      keyCode: code,
      scanCode: scan,
      down: a['down'] == true,
      repeatCount: a['repeatCount'] is int ? a['repeatCount'] as int : 0,
      longFlag: a['longPress'] == true,
      androidName: '${a['name'] ?? ''}',
      device: '${a['device'] ?? ''}',
      native: true,
    ));
    return null;
  }
}

/// Mientras está activa, ninguna tecla mueve el foco ni sale de la pantalla:
/// todas van a quien captura («Probar mando», «Pulsa la tecla»).
class RemoteKeyCapture {
  RemoteKeyCapture._();
  static final RemoteKeyCapture instance = RemoteKeyCapture._();

  void Function(RawKeyPress press)? _listener;
  bool _native = false;
  bool _hooked = false;
  final Set<PhysicalKeyboardKey> _held = {};
  Timer? _drainLimit;

  bool get isActive => _listener != null;

  /// Hay teclas de la captura anterior todavía pulsadas: su «soltar» no debe
  /// llegar a la aplicación (un ATRÁS suelto cerraría la pantalla siguiente).
  bool get isDraining => !isActive && _hooked;

  void start(void Function(RawKeyPress press) listener) {
    _listener = listener;
    _drainLimit?.cancel();
    if (!_hooked) {
      _hooked = true;
      FocusManager.instance.addEarlyKeyEventHandler(_onFlutterKey);
    }
    RemoteKeyPlatform.instance.onKey = _onNativeKey;
    unawaited(RemoteKeyPlatform.instance.setActive(true).then((ok) {
      if (_listener == listener) _native = ok;
    }));
  }

  /// Solo quien empezó la captura la termina.
  void stop(void Function(RawKeyPress press) listener) {
    if (_listener != listener) return;
    _listener = null;
    _native = false;
    RemoteKeyPlatform.instance.onKey = null;
    unawaited(RemoteKeyPlatform.instance.setActive(false));
    if (_held.isEmpty) {
      _unhook();
    } else {
      _drainLimit = Timer(const Duration(seconds: 10), _unhook);
    }
  }

  void _unhook() {
    _drainLimit?.cancel();
    _drainLimit = null;
    _held.clear();
    if (!_hooked || isActive) return;
    _hooked = false;
    FocusManager.instance.removeEarlyKeyEventHandler(_onFlutterKey);
  }

  void _onNativeKey(RawKeyPress press) => _listener?.call(press);

  KeyEventResult _onFlutterKey(KeyEvent event) {
    final listener = _listener;
    final key = RemoteKey.fromEvent(event);
    if (listener == null) {
      // Vaciando: solo se tragan las teclas que ya estaban pulsadas.
      final ours = _held.contains(event.physicalKey);
      if (event is KeyDownEvent) {
        _held.remove(event.physicalKey);
      } else if (event is KeyUpEvent) {
        _held.remove(event.physicalKey);
      }
      if (_held.isEmpty) _unhook();
      return ours && event is! KeyDownEvent
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) _held.add(event.physicalKey);
    if (event is KeyUpEvent) _held.remove(event.physicalKey);
    if (!_native) {
      final code = RemoteKey.androidCodeOf(event.logicalKey);
      final scan = RemoteKey.scanCodeOf(event.physicalKey);
      listener(RawKeyPress(
        key: key,
        keyCode: code,
        // Sin código de exploración, Flutter repite ahí el KEYCODE.
        scanCode: scan == code ? null : scan,
        down: event is! KeyUpEvent,
        repeatCount: event is KeyRepeatEvent ? 1 : 0,
        androidName: event.logicalKey.debugName ?? '',
      ));
    }
    // El volumen se enseña si llega, pero sigue funcionando.
    return RemoteKeys.neverAssignable.contains(key)
        ? KeyEventResult.ignored
        : KeyEventResult.handled;
  }
}

/// Convierte eventos sueltos en pulsaciones cortas o largas.
class PressTracker {
  PressTracker({
    required this.onPress,
    this.onDown,
    this.threshold = const Duration(milliseconds: 450),
  });

  /// [long]: al cumplirse el umbral, sin esperar a soltar. Corta: al soltar.
  final void Function(RawKeyPress press, bool long, Duration held) onPress;
  final void Function(RawKeyPress press)? onDown;
  final Duration threshold;

  final Map<String, _Held> _held = {};

  void add(RawKeyPress press) {
    final id = press.key.id;
    final held = _held[id];
    if (!press.down) {
      _held.remove(id);
      if (held == null) return;
      held.timer.cancel();
      if (!held.fired) onPress(held.press, false, held.watch.elapsed);
      return;
    }
    if (held == null) {
      final h = _Held(press);
      h.timer = Timer(threshold, () => _fire(h));
      _held[id] = h;
      onDown?.call(press);
      return;
    }
    // Android solo repite cuando ya considera larga la pulsación; así cuenta
    // también `input keyevent --longpress`, que no espera entre eventos.
    _fire(held);
  }

  void _fire(_Held h) {
    if (h.fired) return;
    h.fired = true;
    h.timer.cancel();
    onPress(h.press, true, h.watch.elapsed);
  }

  void dispose() {
    for (final h in _held.values) {
      h.timer.cancel();
    }
    _held.clear();
  }
}

class _Held {
  _Held(this.press);
  final RawKeyPress press;
  final Stopwatch watch = Stopwatch()..start();
  late Timer timer;
  bool fired = false;
}
