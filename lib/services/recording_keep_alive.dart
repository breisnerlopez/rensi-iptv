// Grabar con otra app delante o la pantalla apagada: un servicio de Android en
// primer plano que mantiene vivo el proceso mientras dura la grabación. El
// servicio NO graba (eso es del relevo, lib/playback/live_relay): solo evita
// que Android congele o mate la app. Lado Android: recording/RecordingPlugin.kt
// y RecordingService.kt. Qué garantiza y qué no: docs/dev/grabar-servicio.md.
import 'dart:async';
import 'dart:ui';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

/// Los textos del aviso. Nunca llevan el nombre del canal ni del programa.
typedef RecordingNoticeTexts = ({
  String title,
  String text,
  String stop,
  String channel,
  String channelDescription,
});

class RecordingKeepAlive {
  /// [texts] y [askPermission] solo se cambian en las pruebas.
  const RecordingKeepAlive({
    this.texts = noticeTexts,
    this.askPermission = _askSystem,
    this.beatEvery = const Duration(minutes: 1),
  });

  final Future<RecordingNoticeTexts> Function(int count) texts;
  final Future<bool> Function() askPermission;

  /// Cada cuánto se le dice al servicio que Dart sigue vivo. Si pasa tres
  /// minutos sin saberlo, se para solo (ver RecordingService.SILENCE_MS).
  final Duration beatEvery;

  static const channel = MethodChannel('info.breisner.rensi.iptv/recording');

  static final _stops = StreamController<void>.broadcast();
  static final _losses = StreamController<void>.broadcast();
  static bool _listening = false;
  static Timer? _beat;
  static int _count = 0;
  static bool _protected = false;
  // Lo que llevaba la grabación la última vez que se supo, y desde cuándo.
  static int _seconds = 0;
  static DateTime? _since;

  /// Solo hay servicio en Android; en el resto no hace falta y todo es un no-op.
  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Se pidió mantener viva la grabación y no se ha soltado con [stop]. No
  /// dice que el servicio esté: eso es [isProtected].
  static bool get active => _beat != null;

  /// El servicio está en primer plano ahora mismo (lo último que se sabe de
  /// él): la grabación sigue aunque Rensi no esté en pantalla. Fuera de Android
  /// es true mientras esté [active].
  static bool get isProtected => supported ? _protected : active;

  /// El usuario pulsó «Parar» en el aviso (o el servicio llegó a su tope de
  /// 12 h de grabación): quien lleve la grabación la para y llama a [stop]. Si
  /// no lo hace en 15 s, el servicio se para igual (y llega [lost]). Es de
  /// difusión y se puede escuchar antes del primer [start].
  Stream<void> get stopRequested {
    _listen();
    return _stops.stream;
  }

  /// Protección perdida: el servicio terminó sin pedirlo Dart (tarea quitada
  /// de Recientes, «Detener» en el gestor del sistema, tope, silencio). La
  /// grabación puede seguir, pero solo mientras Rensi esté en pantalla; el
  /// envoltorio intenta recuperar el servicio en cada latido. De difusión.
  Stream<void> get lost {
    _listen();
    return _losses.stream;
  }

  /// Arranca el servicio y espera a que esté de verdad en primer plano.
  /// false = no lo está (Android 12+ no deja arrancarlo con la app detrás, o
  /// falló): la grabación solo sigue mientras Rensi esté en pantalla, y quien
  /// llama lo avisa (`rks_not_kept`); se reintenta solo en cada latido hasta
  /// [stop]. [seconds]: lo que ya lleva la grabación. Fuera de Android
  /// devuelve true: no hay nada que mantener.
  Future<bool> start({required int count, int seconds = 0}) async {
    if (count <= 0) {
      await stop();
      return false;
    }
    _count = count;
    _mark(seconds);
    _beat?.cancel();
    _beat = Timer.periodic(beatEvery, (_) => unawaited(_pulse()));
    if (!supported) return true;
    _listen();
    return _protected = await _send('start', count, seconds);
  }

  /// Refresca el aviso: cuántas se graban y cuánto llevan. El reloj del aviso
  /// corre solo, así que basta con llamarlo de vez en cuando (≈30 s) o cuando
  /// cambie [count]. Con `count <= 0` equivale a [stop]. No arranca el servicio.
  Future<void> update({required int count, required int seconds}) async {
    if (count <= 0) return stop();
    if (!active) return;
    _count = count;
    _mark(seconds);
    if (!supported || !_protected) return;
    await _send('update', count, seconds);
  }

  /// Suelta el servicio y quita el aviso. Se puede llamar de más.
  Future<void> stop() async {
    _beat?.cancel();
    _beat = null;
    _count = 0;
    _protected = false;
    _since = null;
    if (!supported) return;
    try {
      await channel.invokeMethod<void>('stop');
    } catch (_) {
      /* sin lado nativo (prueba) */
    }
  }

  /// Android 13+: pide permiso para enseñar avisos. false = denegado: el
  /// servicio funciona igual (la grabación sigue en segundo plano), pero fuera
  /// de Rensi no se ve «Grabando» ni su botón Parar (`rks_no_notice`). En la TV
  /// no se pregunta: ahí los avisos no se ven de ninguna manera.
  Future<bool> askNotifications() async {
    if (!supported) return true;
    try {
      return await askPermission();
    } catch (_) {
      return false;
    }
  }

  static void _mark(int seconds) {
    _seconds = seconds < 0 ? 0 : seconds;
    _since = clock.now();
  }

  static int _elapsed() {
    final since = _since;
    if (since == null) return _seconds;
    final more = clock.now().difference(since).inSeconds;
    return _seconds + (more < 0 ? 0 : more);
  }

  Future<bool> _send(String method, int count, int seconds) async {
    try {
      final t = await texts(count);
      return await channel.invokeMethod<bool>(method, {
            'title': t.title,
            'text': t.text,
            'stop': t.stop,
            'channel': t.channel,
            'channelDescription': t.channelDescription,
            'count': count,
            'seconds': seconds,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Dart sigue vivo. Si el servicio ya no está, se avisa de la pérdida y se
  /// intenta levantar otra vez (solo saldrá bien con Rensi en pantalla), con
  /// el tiempo que lleva la grabación: ni el reloj ni el tope vuelven a cero.
  Future<void> _pulse() async {
    if (!active || !supported) return;
    bool alive;
    try {
      alive =
          await channel.invokeMethod<bool>('beat', {'count': _count}) ?? false;
    } catch (_) {
      return;
    }
    if (!active) return;
    if (alive) {
      _protected = true;
      return;
    }
    _lose();
    final ok = await _send('start', _count, _elapsed());
    if (active) _protected = ok;
  }

  static void _lose() {
    if (!_protected) return;
    _protected = false;
    _losses.add(null);
  }

  static void _listen() {
    if (_listening) return;
    try {
      channel.setMethodCallHandler((call) async {
        if (call.method == 'stopRequested') _stops.add(null);
        if (call.method == 'lost') _lose();
      });
      _listening = true;
    } catch (_) {
      /* aún sin motor: se reintenta en start */
    }
  }

  /// Los textos en el idioma elegido en Rensi (o el del sistema).
  static Future<RecordingNoticeTexts> noticeTexts(int count) async {
    String? code;
    try {
      code = await UserPreferences.getLocale();
    } catch (_) {
      /* el del sistema */
    }
    final locale = code != null && code.isNotEmpty
        ? Locale(code)
        : PlatformDispatcher.instance.locale;
    final loc = lookupAppLocalizations(
      AppLocalizations.supportedLocales.firstWhere(
        (l) => l.languageCode == locale.languageCode,
        orElse: () => const Locale('en'),
      ),
    );
    return (
      title: loc.rks_title,
      text: count > 1 ? loc.rks_count(count) : loc.rks_text,
      stop: loc.rks_stop,
      channel: loc.rks_channel,
      channelDescription: loc.rks_channel_desc,
    );
  }

  static Future<bool> _askSystem() async {
    if (ResponsiveHelper.isTelevisionDevice) return true;
    return (await Permission.notification.request()).isGranted;
  }

  @visibleForTesting
  static void resetForTest() {
    _beat?.cancel();
    _beat = null;
    _count = 0;
    _protected = false;
    _seconds = 0;
    _since = null;
    _listening = false;
  }
}
