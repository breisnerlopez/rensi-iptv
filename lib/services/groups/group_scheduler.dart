import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_endpoints.dart';
import 'package:rensi_iptv/services/groups/group_private.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Cuándo habla el grupo con el servicio por su cuenta. Todo son esperas:
/// nada de esto bloquea el arranque ni la reproducción.
class GroupTiming {
  const GroupTiming({
    this.start = const Duration(seconds: 8),
    this.attentive = const Duration(minutes: 5),
    this.idle = const Duration(minutes: 15),
    this.quiet = const Duration(seconds: 5),
    this.quietPlaying = const Duration(seconds: 30),
    this.retry = const Duration(seconds: 30),
    this.retryMax = const Duration(minutes: 15),
  });

  /// Tras abrir la app.
  final Duration start;

  /// La consulta periódica con la pantalla del grupo abierta.
  final Duration attentive;

  /// Y en el resto de la app.
  final Duration idle;

  /// Calma tras un cambio mío (recomendar, pausar un título) antes de subirlo.
  final Duration quiet;

  /// Lo mismo con el reproductor abierto: mientras se ve algo no sale nada, y
  /// esta espera vuelve a empezar.
  final Duration quietPlaying;

  /// Primer reintento tras un fallo de red; después se va doblando.
  final Duration retry;
  final Duration retryMax;
}

/// Hace que el grupo se ponga al día solo: poco después de abrir la app, cada
/// cierto tiempo, y poco después de cada cambio mío.
///
/// - Nunca mientras se reproduce: la reproducción no comparte red ni
///   procesador con esto.
/// - Nunca con la app en segundo plano, salvo subir lo pendiente al salir.
/// - Dentro del presupuesto diario del aparato, y sin una sola petición con la
///   cuota del servicio agotada (eso lo garantiza [GroupService]).
class GroupScheduler with WidgetsBindingObserver {
  GroupScheduler(
    this.service, {
    this.timing = const GroupTiming(),
    bool Function()? isBusy,
    String? Function()? playlist,
    DateTime Function()? now,
  })  : _now = now,
        _isBusy = isBusy ?? (() => PlayerState.isPlayerActive),
        _playlist = playlist ?? (() => AppState.currentPlaylist?.id);

  static GroupScheduler? _app;

  /// El de la app. Null hasta [startForApp] o si no hay servicio.
  static GroupScheduler? get app => _app;

  /// Se llama una vez al abrir la app. Sin servicio configurado no hace nada;
  /// sin grupo, espera a que se cree o se entre en uno sin tocar la red.
  static Future<void> startForApp() async {
    if (_app != null) return;
    try {
      // Compilada sin servicio, la función no existe: ni se crea el servicio
      // ni se lee nada de lo suyo (almacén seguro, fichero, base de datos).
      if (!(await GroupConfig.load()).isConfigured) return;
      final service = await GroupService.instance();
      if (!service.isConfigured || _app != null) return;
      _app = GroupScheduler(service)..start();
    } catch (e) {
      // Los grupos nunca impiden abrir la app.
      debugPrint('grupos: no arrancan (${e.runtimeType})');
    }
  }

  final GroupService service;
  final GroupTiming timing;
  final bool Function() _isBusy;
  final String? Function() _playlist;

  /// El reloj con el que se apuntan las sesiones privadas (el del historial).
  final DateTime Function()? _now;

  /// Lo visto en una sesión que pasa a incógnito deja de compartirse.
  GroupPrivateWatch? _private;

  static const _transient = {GroupError.offline, GroupError.server};

  Timer? _first, _periodic, _push, _retry;
  StreamSubscription<void>? _history;
  bool _started = false;
  bool _foreground = true;
  bool _attentive = false;

  /// Hay un cambio mío esperando a subir.
  bool _wanted = false;

  /// Lo mismo, recordado entre aperturas de la app: si se cierra (o se apaga
  /// la TV) antes de subirlo, se sube al volver. Importa sobre todo para lo
  /// que hay que RETIRAR: un título que pasó a incógnito no puede quedarse
  /// a la vista de los demás hasta la siguiente consulta periódica.
  static const prefWanted = 'grupos_por_subir';

  Future<void> _remember(bool wanted) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (wanted) {
        await prefs.setBool(prefWanted, true);
      } else {
        await prefs.remove(prefWanted);
      }
    } catch (_) {
      // Sin poder apuntarlo, queda la consulta periódica.
    }
  }

  Future<void> _recall() async {
    bool wanted;
    try {
      wanted =
          (await SharedPreferences.getInstance()).getBool(prefWanted) ?? false;
    } catch (_) {
      return;
    }
    if (!wanted || !_started || _wanted) return;
    if (!service.hasGroup) {
      // Ya no hay a quién subírselo.
      unawaited(_remember(false));
      return;
    }
    _wanted = true;
    _schedule(_isBusy() ? timing.quietPlaying : timing.quiet);
  }
  int _failures = 0;

  bool get isStarted => _started;

  /// Empieza. No hace nada si la función no existe en esta compilación.
  void start() {
    if (_started || !service.isConfigured) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    service.onLocalChange = changed;
    _history = EventBus().on<dynamic>('history_changed').listen((_) {
      changed();
    });
    _private = GroupPrivateWatch(
      playlist: _playlist,
      isPlaying: _isBusy,
      onMarked: changed,
      now: _now,
    )..start();
    _first = Timer(timing.start, () => unawaited(_poll()));
    _rearm();
    unawaited(_recall());
  }

  void stop() {
    if (!_started) return;
    _started = false;
    WidgetsBinding.instance.removeObserver(this);
    if (service.onLocalChange == changed) service.onLocalChange = null;
    unawaited(_history?.cancel());
    _private?.stop();
    _private = null;
    for (final t in [_first, _periodic, _push, _retry]) {
      t?.cancel();
    }
    _first = _periodic = _push = _retry = null;
    _history = null;
    _wanted = false;
    _failures = 0;
  }

  /// La pantalla del grupo está abierta: se consulta más a menudo.
  set attentive(bool on) {
    if (_attentive == on) return;
    _attentive = on;
    if (_started) _rearm();
  }

  void _rearm() {
    _periodic?.cancel();
    _periodic = Timer.periodic(
      _attentive ? timing.attentive : timing.idle,
      (_) => unawaited(_poll()),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final was = _foreground;
    _foreground = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.paused && _wanted && !_isBusy()) {
      // Lo que quede por subir no espera: puede que apaguen la TV.
      _push?.cancel();
      unawaited(_upload());
    } else if (_foreground && !was) {
      unawaited(_poll());
    }
  }

  /// Algo mío cambió: sube cuando pase la calma.
  void changed() {
    if (!_started || !service.hasGroup) return;
    if (!_wanted) unawaited(_remember(true));
    _wanted = true;
    _schedule(_isBusy() ? timing.quietPlaying : timing.quiet);
  }

  void _schedule(Duration delay) {
    _push?.cancel();
    _push = Timer(delay, () => unawaited(_upload()));
  }

  /// La consulta que la app hace sola.
  Future<void> _poll() async {
    if (!_started || !_foreground || _isBusy() || !service.hasGroup) return;
    await _run(auto: true);
  }

  Future<void> _upload() async {
    if (!_started || !service.hasGroup) return;
    if (_isBusy()) {
      // Sigue reproduciendo: nada sale todavía.
      _schedule(timing.quietPlaying);
      return;
    }
    await _run(auto: false, push: true);
  }

  Future<void> _run({required bool auto, bool push = false}) async {
    _retry?.cancel();
    final ok = await service.sync(auto: auto, push: push);
    if (!_started) return;
    if (ok) {
      _failures = 0;
      _wanted = service.hasPending;
      if (!_wanted) unawaited(_remember(false));
      // El servicio no admite otra subida tan pronto: se vuelve cuando pueda.
      if (_wanted) {
        _schedule(service.backend!.minWriteGap + const Duration(seconds: 5));
      }
      return;
    }
    final error = service.error;
    if (error == null || !_transient.contains(error)) return;
    // Red caída: 30 s, 1 min, 2 min… hasta un cuarto de hora. La cuota
    // agotada no pasa por aquí: hasta su renovación no se pide nada.
    _failures++;
    var delay = timing.retry * (1 << (_failures - 1).clamp(0, 10));
    if (delay > timing.retryMax) delay = timing.retryMax;
    _retry = Timer(delay, () {
      if (_foreground && !_isBusy()) unawaited(_run(auto: auto, push: push));
    });
  }
}
