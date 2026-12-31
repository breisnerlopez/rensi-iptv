import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/input/key_bindings.dart';
import 'package:rensi_iptv/input/remote_actions.dart';
import 'package:rensi_iptv/input/remote_bindings_store.dart';
import 'package:rensi_iptv/input/remote_context.dart';
import 'package:rensi_iptv/input/remote_key.dart';
import 'package:rensi_iptv/input/remote_key_capture.dart';
import 'package:rensi_iptv/input/remote_toast.dart';
import 'package:rensi_iptv/input/rensi_action.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/player_state.dart';

/// Aplica el mapa de teclas a TODA la aplicación, antes de que la pulsación
/// llegue a ningún widget. Se instala una vez, en `main()`:
///
/// ```dart
/// RemoteKeyInterceptor.instance.install();
/// ```
///
/// - Tecla **sin cambios del usuario**: pasa intacta. Quien la maneja hoy la
///   sigue manejando igual, pulsación larga incluida.
/// - Tecla **cambiada**: no llega como tal. Se ejecuta su acción o se entrega al
///   foco la tecla lógica que la representa.
/// - Tecla sin cambios que **nadie ha usado**: se intenta su acción de fábrica
///   (GUIDE en una película abre Audio y subtítulos aunque el reproductor no
///   conozca GUIDE).
/// - ATRÁS mantenido: su acción larga a los 450 ms; a los 5 s, además, vuelve
///   todo el mapa a fábrica.
/// - Mientras se escribe no se toca nada.
class RemoteKeyInterceptor with WidgetsBindingObserver {
  RemoteKeyInterceptor._();
  static final RemoteKeyInterceptor instance = RemoteKeyInterceptor._();

  static const Duration longPress = Duration(milliseconds: 450);
  static const Duration emergency = Duration(seconds: 5);

  bool _installed = false;
  final Map<PhysicalKeyboardKey, _Press> _presses = {};
  Timer? _emergencyTimer;

  /// Una pulsación de ATRÁS tiene un solo dueño. Si algún widget actúa al bajar
  /// la tecla, el foco ya está en otro sitio al soltarla: sin dueño, ese «soltar»
  /// vuelve a Android, que lo convierte en otro ATRÁS (`popRoute`) y retrocede
  /// dos niveles. Desde Android 16 el `popRoute` llega incluso consumida.
  ///
  /// [_backUsed]: la pulsación en curso, o la recién soltada, ya hizo aquí lo
  /// suyo. Se supone al bajar y se desmiente en [_late] si nadie la quiso.
  static const Duration backEcho = Duration(milliseconds: 400);
  bool _backHeld = false;
  bool _backUsed = false;
  DateTime? _backReleased;
  int _ownPops = 0;

  @visibleForTesting
  DateTime Function() now = DateTime.now;

  KeyBindings get _bindings => RemoteBindingsStore.instance.bindings;

  void install() {
    if (_installed) return;
    _installed = true;
    WidgetsBinding.instance.addObserver(this);
    FocusManager.instance.addEarlyKeyEventHandler(_early);
    FocusManager.instance.addLateKeyEventHandler(_late);
    unawaited(RemoteBindingsStore.instance.ensureLoaded());
  }

  @visibleForTesting
  void uninstall() {
    if (!_installed) return;
    _installed = false;
    _cancelAll();
    now = DateTime.now;
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeEarlyKeyEventHandler(_early);
    FocusManager.instance.removeLateKeyEventHandler(_late);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Con la aplicación fuera de primer plano no llega el «soltar».
    if (state != AppLifecycleState.resumed) _cancelAll();
  }

  @override
  Future<bool> didPopRoute() async {
    if (_ownPops > 0) {
      _ownPops--;
      return false;
    }
    if (!_backUsed) return false;
    final released = _backReleased;
    final echo =
        _backHeld || (released != null && now().difference(released) < backEcho);
    // Un solo eco tras soltar: el siguiente «atrás» es del usuario (gesto).
    if (!_backHeld) _backUsed = false;
    return echo;
  }

  void _trackBack(KeyEvent event) {
    // Los paneles del reproductor la dejan puesta para descartar ellos el eco.
    // Ya se descarta aquí: olvidada, se comería el siguiente ATRÁS.
    PlayerState.overlayClosedByBack = false;
    if (event is KeyDownEvent) {
      _backHeld = true;
      _backReleased = null;
      _backUsed = true;
    } else if (event is KeyUpEvent) {
      _backHeld = false;
      _backReleased = now();
    }
  }

  void _cancelAll() {
    _backHeld = _backUsed = false;
    _ownPops = 0;
    _emergencyTimer?.cancel();
    _emergencyTimer = null;
    for (final p in _presses.values) {
      p.cancel();
    }
    _presses.clear();
  }

  // --- Antes de los widgets -------------------------------------------------

  KeyEventResult _early(KeyEvent event) {
    // Bajo el PIN de la app ningún botón actúa sobre lo que no se ve.
    if (AppLock.locked.value) {
      _cancelAll();
      return KeyEventResult.ignored;
    }
    final key = _bindings.canonical(RemoteKey.fromEvent(event));
    if (key == RemoteKeys.back) {
      _watchEmergency(event);
      _trackBack(event);
    }
    if (RemoteKeyCapture.instance.isActive ||
        RemoteKeyCapture.instance.isDraining) {
      return KeyEventResult.ignored;
    }

    if (event is KeyDownEvent) {
      unawaited(RemoteBindingsStore.instance.refreshIfChanged());
      _presses.remove(event.physicalKey)?.cancel();
      final info = RemoteContextInfo.current();
      if (info.context == RemoteContext.text) return KeyEventResult.ignored;
      final locked = info.onControls && key.group == KeyGroup.core;
      if (!locked && _bindings.isCustomized(info.context, key)) {
        final press = _Press(this, key, info, event);
        _presses[event.physicalKey] = press..begin();
        return KeyEventResult.handled;
      }
      if (key == RemoteKeys.back) {
        // Solo se vigila: la pulsación corta sigue su camino de siempre.
        _presses[event.physicalKey] =
            _Press(this, key, info, event, observing: true)..begin();
      }
      return KeyEventResult.ignored;
    }

    final press = _presses[event.physicalKey];
    if (press == null) return KeyEventResult.ignored;
    if (event is KeyUpEvent) {
      _presses.remove(event.physicalKey);
      return press.end(event);
    }
    return press.repeat(event);
  }

  // --- Lo que nadie ha usado ------------------------------------------------

  KeyEventResult _late(KeyEvent event) {
    if (!AppLock.locked.value &&
        _bindings.canonical(RemoteKey.fromEvent(event)) == RemoteKeys.back) {
      if (event is KeyDownEvent) {
        _backUsed = RemoteKeyCapture.instance.isActive;
      } else if (_backUsed) {
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent ||
        AppLock.locked.value ||
        RemoteKeyCapture.instance.isActive ||
        _presses.containsKey(event.physicalKey)) {
      return KeyEventResult.ignored;
    }
    final key = _bindings.canonical(RemoteKey.fromEvent(event));
    if (key.group == KeyGroup.core ||
        RemoteKeys.neverAssignable.contains(key)) {
      return KeyEventResult.ignored;
    }
    final info = RemoteContextInfo.current();
    if (info.context == RemoteContext.text) return KeyEventResult.ignored;
    final useful = KeyPress.values.any((p) => RemoteActions.canRunDirectly(
        _bindings.actionOf(info.context, key, p), info));
    if (!useful) return KeyEventResult.ignored;
    _presses[event.physicalKey] =
        _Press(this, key, info, event, unclaimed: true)..begin();
    return KeyEventResult.handled;
  }

  // --- Emergencia -----------------------------------------------------------

  void _watchEmergency(KeyEvent event) {
    if (event is KeyDownEvent) {
      _emergencyTimer?.cancel();
      _emergencyTimer = Timer(emergency, () {
        _emergencyTimer = null;
        unawaited(RemoteBindingsStore.instance.resetAll());
        RemoteToast.show((c) => c.loc.map_toast_emergency);
      });
    } else if (event is KeyUpEvent) {
      _emergencyTimer?.cancel();
      _emergencyTimer = null;
    }
  }

  // --- Entrega --------------------------------------------------------------

  /// Entrega un evento al árbol de foco como si acabara de llegar.
  static bool dispatch(KeyEvent event) {
    final focus = FocusManager.instance.primaryFocus;
    if (focus == null) return false;
    for (final node in [focus, ...focus.ancestors]) {
      switch (node.onKeyEvent?.call(node, event)) {
        case KeyEventResult.handled:
          return true;
        case KeyEventResult.skipRemainingHandlers:
          return false;
        case KeyEventResult.ignored || null:
      }
    }
    return false;
  }

  /// ATRÁS que ningún widget consumió: el mismo mensaje que manda Android.
  void systemBack() {
    _ownPops++;
    ui.channelBuffers.push(
      SystemChannels.navigation.name,
      SystemChannels.navigation.codec
          .encodeMethodCall(const MethodCall('popRoute')),
      (_) {},
    );
  }
}

/// Una tecla pulsada, desde que baja hasta que se suelta.
class _Press {
  _Press(
    this.owner,
    this.key,
    this.info,
    this.down, {
    this.observing = false,
    this.unclaimed = false,
  });

  final RemoteKeyInterceptor owner;
  final RemoteKey key;
  final RemoteContextInfo info;
  final KeyEvent down;

  /// ATRÁS sin cambiar: solo se añade la acción larga.
  final bool observing;

  /// Llegó tras rechazarla todos los widgets: solo ejecución directa.
  final bool unclaimed;

  Timer? _timer;
  bool _fired = false;
  LogicalKeyboardKey? _streaming;

  ResolvedBinding _of(KeyPress p) =>
      owner._bindings.resolve(info.context, key, p);

  /// «Ignorar» elegido por el usuario también es una acción larga: mantener no
  /// debe disparar la corta.
  /// Una de fábrica que hoy no ejecuta nadie no cuenta: se comería la corta.
  late final bool _hasLong = () {
    final long = _of(KeyPress.long);
    return long.isUser ||
        RemoteActions.canRunDirectly(long.action, info) ||
        (!unclaimed && RemoteActions.syntheticKeyOf(long.action) != null);
  }();

  void begin() {
    if (_hasLong) {
      _timer = Timer(RemoteKeyInterceptor.longPress, _fireLong);
    } else if (!observing) {
      _runShort(held: true);
    }
  }

  void cancel() => _timer?.cancel();

  KeyEventResult repeat(KeyEvent event) {
    if (_hasLong) {
      // Android solo repite cuando ya considera larga la pulsación (≥ 400 ms).
      // Además es lo único que distingue a `input keyevent --longpress`, que
      // manda bajar, repetir y soltar sin esperar.
      _fireLong();
      return KeyEventResult.handled;
    }
    if (observing) return KeyEventResult.ignored;
    final short = _of(KeyPress.short);
    if (_streaming != null) {
      if (!short.isUser ||
          short.action.repeatable ||
          // Los reproductores miden ellos el OK mantenido; repetirlo abriría y
          // cerraría sus opciones.
          (short.action == RensiAction.activate && !info.context.isPlayer)) {
        RemoteKeyInterceptor.dispatch(KeyRepeatEvent(
          physicalKey: down.physicalKey,
          logicalKey: _streaming!,
          timeStamp: event.timeStamp,
        ));
      }
    } else if (short.action.repeatable) {
      RemoteActions.runDirectly(short.action, info);
    }
    return KeyEventResult.handled;
  }

  KeyEventResult end(KeyEvent event) {
    cancel();
    if (observing) {
      return _fired ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    if (_streaming != null) {
      _up(_streaming!, event.timeStamp);
      _streaming = null;
    } else if (_hasLong && !_fired) {
      _runShort(held: false);
    }
    return KeyEventResult.handled;
  }

  void _fireLong() {
    if (_fired) return;
    _fired = true;
    cancel();
    if (key == RemoteKeys.back) owner._backUsed = true;
    // Un widget que ya actuó al bajar la tecla puede estar midiendo él mismo
    // cuánto dura. Para él la pulsación acaba aquí: si no, su acción larga se
    // sumaría a esta (cerrar el reproductor y además la ficha).
    if (observing) _up(down.logicalKey, down.timeStamp);
    _perform(_of(KeyPress.long).action, held: false);
  }

  void _runShort({required bool held}) {
    final short = _of(KeyPress.short);
    // El usuario solo cambió la larga: la corta es la tecla de siempre.
    if (!short.isUser && !unclaimed) {
      final original = RemoteKeys.logicalOf(key) ?? down.logicalKey;
      if (_send(original, held: held)) return;
      if (key == RemoteKeys.back) {
        owner.systemBack();
      } else {
        RemoteActions.runDirectly(short.action, info);
      }
      return;
    }
    _perform(short.action, held: held);
  }

  void _perform(RensiAction action, {required bool held}) {
    if (action == RensiAction.none) return;
    if (RemoteActions.runDirectly(action, info)) return;
    if (unclaimed) return;
    final synthetic = RemoteActions.syntheticKeyOf(action);
    if (synthetic != null) {
      final used = _send(synthetic, held: held);
      if (!used && action == RensiAction.back) {
        owner.systemBack();
      }
      return;
    }
    // Un botón que no responde parece roto: se dice por qué. Solo si lo eligió
    // el usuario; una larga de fábrica sin dueño no molesta.
    if (KeyPress.values.any((p) => _of(p).isUser && _of(p).action == action)) {
      RemoteToast.show((c) => c.loc.map_toast_unavailable);
    }
  }

  bool _send(LogicalKeyboardKey logical, {required bool held}) {
    final used = RemoteKeyInterceptor.dispatch(KeyDownEvent(
      physicalKey: down.physicalKey,
      logicalKey: logical,
      timeStamp: down.timeStamp,
    ));
    if (held) {
      _streaming = logical;
    } else {
      _up(logical, down.timeStamp);
    }
    return used;
  }

  void _up(LogicalKeyboardKey logical, Duration timeStamp) {
    RemoteKeyInterceptor.dispatch(KeyUpEvent(
      physicalKey: down.physicalKey,
      logicalKey: logical,
      timeStamp: timeStamp,
    ));
  }
}
