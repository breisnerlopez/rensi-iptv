// Grabar con otra app delante o la pantalla apagada: un servicio de Android en
// primer plano que mantiene vivo el proceso mientras dura la grabación. El
// servicio NO graba (eso es del relevo, lib/playback/live_relay): solo evita
// que Android congele o mate la app. Lado Android: recording/RecordingPlugin.kt
// y RecordingService.kt. Qué garantiza y qué no: docs/dev/grabar-servicio.md.
import 'dart:async';
import 'dart:ui';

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
  static bool _listening = false;
  static Timer? _beat;
  static int _count = 0;

  /// Solo hay servicio en Android; en el resto no hace falta y todo es un no-op.
  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Se pidió mantener viva la grabación y no se ha soltado.
  static bool get active => _beat != null;

  /// El usuario pulsó «Parar» en el aviso (o el servicio llegó a su tope de
  /// 12 h): quien lleve la grabación la para y llama a [stop]. Si no lo hace en
  /// 15 s, el servicio se para igual. Es de difusión y se puede escuchar antes
  /// del primer [start].
  Stream<void> get stopRequested {
    _listen();
    return _stops.stream;
  }

  /// Arranca el servicio (o lo refresca si ya está). false = Android no lo dejó
  /// (con la app detrás en Android 12+): la grabación solo sigue mientras Rensi
  /// esté en pantalla, y quien llama lo avisa (`rks_not_kept`). Fuera de
  /// Android devuelve true: no hay nada que mantener.
  Future<bool> start({required int count}) async {
    if (!supported) return true;
    if (count <= 0) {
      await stop();
      return false;
    }
    _listen();
    final ok = await _send('start', count, 0);
    if (ok) {
      _count = count;
      _beat?.cancel();
      _beat = Timer.periodic(beatEvery, (_) => unawaited(_pulse()));
    }
    return ok;
  }

  /// Refresca el aviso: cuántas se graban y cuánto llevan. El reloj del aviso
  /// corre solo, así que basta con llamarlo de vez en cuando (≈30 s) o cuando
  /// cambie [count]. Con `count <= 0` equivale a [stop]. No arranca el servicio.
  Future<void> update({required int count, required int seconds}) async {
    if (!supported) return;
    if (count <= 0) return stop();
    if (!active) return;
    _count = count;
    await _send('update', count, seconds);
  }

  /// Suelta el servicio y quita el aviso. Se puede llamar de más.
  Future<void> stop() async {
    _beat?.cancel();
    _beat = null;
    _count = 0;
    if (!supported) return;
    try {
      await channel.invokeMethod<void>('stop');
    } catch (_) {/* sin lado nativo (prueba) */}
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

  /// Dart sigue vivo. Si el servicio ya no está (lo paró el sistema), se
  /// intenta levantar otra vez: solo saldrá bien con Rensi en pantalla.
  Future<void> _pulse() async {
    if (!active) return;
    bool alive;
    try {
      alive = await channel.invokeMethod<bool>('beat') ?? false;
    } catch (_) {
      return;
    }
    if (!alive && active) await _send('start', _count, 0);
  }

  static void _listen() {
    if (_listening) return;
    try {
      channel.setMethodCallHandler((call) async {
        if (call.method == 'stopRequested') _stops.add(null);
      });
      _listening = true;
    } catch (_) {/* aún sin motor: se reintenta en start */}
  }

  /// Los textos en el idioma elegido en Rensi (o el del sistema).
  static Future<RecordingNoticeTexts> noticeTexts(int count) async {
    String? code;
    try {
      code = await UserPreferences.getLocale();
    } catch (_) {/* el del sistema */}
    final locale = code != null && code.isNotEmpty
        ? Locale(code)
        : PlatformDispatcher.instance.locale;
    final loc = lookupAppLocalizations(AppLocalizations.supportedLocales
        .firstWhere((l) => l.languageCode == locale.languageCode,
            orElse: () => const Locale('en')));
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
    _listening = false;
  }
}
