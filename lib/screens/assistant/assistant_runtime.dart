import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/diagnostics/diagnostic_log.dart';
import 'package:rensi_iptv/repositories/prefs/asistente_prefs.dart';
import 'package:rensi_iptv/screens/assistant/assistant_app_host.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/assistant/assistant_key_check.dart';
import 'package:rensi_iptv/services/assistant/assistant_session.dart';
import 'package:rensi_iptv/services/assistant/assistant_tools.dart';
import 'package:rensi_iptv/services/assistant/openai_compatible_provider.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart';
import 'package:rensi_iptv/services/commands/areas/asistente_commands.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

/// La conversación en curso. Vive mientras la app está abierta: salir del
/// apartado y volver no la pierde, y nunca se guarda en disco.
class AssistantRuntime {
  AssistantRuntime._();
  static final AssistantRuntime instance = AssistantRuntime._();

  /// La pantalla del asistente, cuando está a la vista.
  BuildContext? anchor;

  late final AssistantAppHost host = AssistantAppHost(
      () => anchor ?? appNavigatorKey.currentContext!);

  late final AssistantToolbox toolbox = () {
    final box = AssistantToolbox(host: host);
    // Sus órdenes, en el registro común: todo lo que pide el modelo pasa por
    // la misma puerta que lo que piden otra TV o el móvil.
    AppCommands.instance.install(assistantArea(box));
    return box;
  }();

  late final AssistantSession session = AssistantSession(
    toolbox: toolbox,
    runOrder: (name, args) => runAssistantOrder(toolbox, name, args),
    context: () => AssistantContext(
      languageName: _languageName(_locale()),
      isTv: ResponsiveHelper.isTelevisionDevice,
    ),
    providerFor: OpenAiCompatibleProvider.new,
    onOrder: logOrder,
    onModelGone: repairAssistantModel,
    onServiceCall: () => unawaited(countCall()),
  );

  /// Solo nombres de órdenes que existen: uno inventado por el modelo es
  /// texto libre y no se escribe.
  static void logOrder(String order, AssistantDoneKind? done) {
    final name = AssistantToolbox.levels.containsKey(order) ? order : '?';
    final line = done == null ? name : '$name: ${done.name}';
    DiagnosticLog.instance.info('asistente', line);
    orders.add((DateTime.now(), line));
    if (orders.length > 30) orders.removeAt(0);
    changes.value++;
  }

  /// Lo último que ejecutó, para Diagnóstico: el nombre de la orden y cómo
  /// acabó. Ni frases, ni títulos, ni la clave. Solo en memoria.
  static final List<(DateTime, String)> orders = [];
  static final ValueNotifier<int> changes = ValueNotifier(0);

  int _asked = 0;
  String _askedDay = '';
  bool _dayLoaded = false;

  /// Para los tests: el reloj.
  @visibleForTesting
  DateTime Function() now = DateTime.now;

  String _today() {
    final d = now();
    return '${d.year}-${'${d.month}'.padLeft(2, '0')}-'
        '${'${d.day}'.padLeft(2, '0')}';
  }

  /// Lee el contador guardado: cerrar la app no lo pone a cero.
  Future<void> loadDay() async {
    if (_dayLoaded) return;
    _dayLoaded = true;
    try {
      final parts = (await assistantDay.read()).split(' ');
      if (parts.length == 2) {
        _askedDay = parts[0];
        _asked = int.tryParse(parts[1]) ?? 0;
      }
    } catch (_) {
      // Sin el guardado, cuenta desde aquí.
    }
    changes.value++;
  }

  @visibleForTesting
  void debugForgetDay() {
    _dayLoaded = false;
    _asked = 0;
    _askedDay = '';
  }

  /// Llamadas hechas hoy al servicio.
  int get askedToday => _today() == _askedDay ? _asked : 0;

  /// El tope del día si ya se ha alcanzado; null si se puede pedir.
  ///
  /// Se mira al EMPEZAR cada petición, no entre sus llamadas: cortar a
  /// mitad dejaría algo a medio hacer. Peor caso: la petición que empieza
  /// con una llamada de margen hace las suyas (`AssistantSession.maxRounds`
  /// vueltas + la respuesta, y una más si hubo que cambiar de modelo), así
  /// que el día puede acabar, como mucho, esas llamadas por encima del tope.
  Future<int?> limitReached() async {
    await loadDay();
    final cap = await assistantDailyCap.read();
    return cap > 0 && askedToday >= cap ? cap : null;
  }

  /// Cuenta una llamada REAL al servicio (lo que cobra), no una petición del
  /// usuario: una petición son varias. También en el registro de
  /// diagnóstico: cuántas, no cuáles.
  Future<void> countCall() async {
    await loadDay();
    final day = _today();
    if (day != _askedDay) {
      _askedDay = day;
      _asked = 0;
    }
    _asked++;
    DiagnosticLog.instance.info('asistente', 'llamadas hoy: $_asked');
    changes.value++;
    try {
      await assistantDay.write('$day $_asked');
    } catch (_) {
      // Sin poder guardarlo, el tope vale hasta cerrar la app.
    }
  }

  Locale _locale() {
    final context = anchor ?? appNavigatorKey.currentContext;
    return context == null
        ? WidgetsBinding.instance.platformDispatcher.locale
        : Localizations.localeOf(context);
  }

  static String _languageName(Locale l) => switch (l.languageCode) {
        'es' => 'Spanish',
        'en' => 'English',
        'tr' => 'Turkish',
        'fr' => 'French',
        'de' => 'German',
        'pt' => 'Portuguese',
        'ru' => 'Russian',
        'hi' => 'Hindi',
        'ar' => 'Arabic',
        'zh' => 'Chinese',
        _ => 'English',
      };

  /// Apunta una petición en «Pedido hace poco».
  static Future<void> remember(String phrase) async {
    final clean = phrase.trim();
    if (clean.isEmpty) return;
    final now = await assistantRecent.read();
    await assistantRecent.write([
      clean,
      for (final p in now)
        if (p.toLowerCase() != clean.toLowerCase()) p,
    ].take(6).toList());
  }

  static Future<void> forgetRecent() => assistantRecent.remove();
}
