import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// De dónde salió la respuesta a «¿es una TV?».
enum TelevisionSource { arranque, canal, recordado, ninguna }

/// Resuelve si el aparato es una TV sin depender de una única consulta.
///
/// Dart arranca ANTES de que `MainActivity` registre sus canales
/// (audio_service lo lanza al crear el motor). Por eso, en orden:
/// 1. `arranque`: lo que la parte nativa dejó en el entorno del proceso antes de
///    crear el motor. Síncrono.
/// 2. `canal`: consulta con reintentos acotados.
/// 3. `recordado`: la última respuesta nativa de este aparato, mientras los
///    reintentos siguen en segundo plano.
/// Una respuesta que llegue tarde corrige el valor y redibuja la interfaz.
class TelevisionSignal {
  TelevisionSignal({
    String? Function()? readBoot,
    Future<bool?> Function()? askPlatform,
    bool? hasPlatform,
    void Function(String line)? log,
    this.retryDelay = const Duration(milliseconds: 100),
    this.answerTimeout = const Duration(milliseconds: 500),
    this.attemptsBeforeFirstFrame = 10,
    this.attemptsInBackground = 100,
  })  : _readBoot = readBoot ?? _bootFromEnvironment,
        _askPlatform = askPlatform ?? _askOverChannel,
        _hasPlatform = hasPlatform ?? _isAndroid,
        _log = log ?? (_isAndroid ? debugPrint : _silent);

  static const _query = MethodChannel('info.breisner.rensi.iptv/pip');
  static const _push = MethodChannel('info.breisner.rensi.iptv/tv');

  /// Del aparato, no del usuario: NO va en la copia de seguridad.
  static const rememberedKey = 'device_is_television';

  final String? Function() _readBoot;
  final Future<bool?> Function() _askPlatform;
  final bool _hasPlatform;
  final void Function(String line) _log;
  final Duration retryDelay, answerTimeout;
  final int attemptsBeforeFirstFrame, attemptsInBackground;

  final ValueNotifier<bool> _value = ValueNotifier(false);

  /// Avisa solo de los cambios; quien decide algo en `initState` según sea TV
  /// debe escucharlo.
  ValueListenable<bool> get listenable => _value;
  bool get value => _value.value;

  TelevisionSource _source = TelevisionSource.ninguna;
  TelevisionSource get source => _source;

  int _run = 0;
  bool _started = false;

  /// Llamar en `main()` antes de `runApp`.
  Future<void> init() async {
    final run = ++_run;
    _started = false;
    _push.setMethodCallHandler((call) async {
      if (call.method == 'onTelevision' && call.arguments is bool) {
        _native(call.arguments as bool, TelevisionSource.canal);
      }
    });

    final boot = _readBoot();
    if (boot == '1' || boot == '0') {
      _native(boot == '1', TelevisionSource.arranque);
    } else {
      final first = await _ask();
      if (run != _run) return;
      if (first != null) {
        _native(first, TelevisionSource.canal);
      } else {
        await _recover(run);
      }
    }
    if (run == _run) _started = true;
  }

  Future<void> _recover(int run) async {
    final remembered = await _remembered();
    if (run != _run) return;
    // Una respuesta empujada mientras se leía lo guardado manda.
    if (_answered(run)) return;
    if (remembered != null) {
      _set(remembered, TelevisionSource.recordado);
    } else {
      _set(false, TelevisionSource.ninguna);
      // Sin nada recordado, esperar un poco vale más que un primer fotograma de
      // teléfono en una TV.
      if (_hasPlatform && await _retry(run, attemptsBeforeFirstFrame)) return;
    }
    if (_hasPlatform && run == _run) {
      unawaited(_retry(run, attemptsInBackground));
    }
  }

  int _answeredRun = -1;
  bool _answered(int run) => _answeredRun == run;

  Future<bool> _retry(int run, int attempts) async {
    for (var i = 0; i < attempts; i++) {
      await Future<void>.delayed(retryDelay);
      if (run != _run || _answered(run)) return true;
      final answer = await _ask();
      if (run != _run || _answered(run)) return true;
      if (answer != null) {
        _native(answer, TelevisionSource.canal);
        return true;
      }
    }
    return false;
  }

  /// `null` = nadie contestó, que no es lo mismo que «no es una TV».
  Future<bool?> _ask() async {
    try {
      return await _askPlatform().timeout(answerTimeout);
    } catch (_) {
      return null;
    }
  }

  void _native(bool tv, TelevisionSource source) {
    final repeated = _answered(_run) && _value.value == tv;
    _answeredRun = _run;
    if (repeated) return;
    _set(tv, source);
    unawaited(_remember(tv));
  }

  void _set(bool tv, TelevisionSource source) {
    final changed = _value.value != tv;
    _source = source;
    _value.value = tv;
    _log('RENSI_NATIVE tv=$tv fuente=${source.name}');
    if (changed && _started) _rebuildInterface();
  }

  static Future<bool?> _remembered() async {
    try {
      return (await SharedPreferences.getInstance()).getBool(rememberedKey);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _remember(bool tv) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(rememberedKey) != tv) {
        await prefs.setBool(rememberedKey, tv);
      }
    } catch (_) {
      // Solo se pierde el respaldo de la próxima sesión.
    }
  }

  /// Redibuja todo sin perder estado ni navegación: el valor se lee como
  /// estático en muchas pantallas, así que ninguna se enteraría sola.
  static void _rebuildInterface() {
    void mark() {
      void visit(Element element) {
        element.markNeedsBuild();
        element.visitChildren(visit);
      }

      WidgetsBinding.instance.rootElement?.visitChildren(visit);
    }

    final scheduler = SchedulerBinding.instance;
    if (scheduler.schedulerPhase == SchedulerPhase.idle) {
      mark();
    } else {
      scheduler.addPostFrameCallback((_) => mark());
      scheduler.ensureVisualUpdate();
    }
  }

  static bool get _isAndroid {
    try {
      return Platform.isAndroid;
    } catch (_) {
      return false; // web
    }
  }

  static String? _bootFromEnvironment() {
    try {
      return _isAndroid ? Platform.environment['RENSI_TV'] : null;
    } catch (_) {
      return null;
    }
  }

  static Future<bool?> _askOverChannel() =>
      _query.invokeMethod<bool>('isTelevision');

  static void _silent(String _) {}
}
