import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/diagnostics/diagnostic_log.dart';
import 'package:rensi_iptv/repositories/prefs/asistente_prefs.dart';
import 'package:rensi_iptv/screens/assistant/assistant_app_host.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/assistant/assistant_session.dart';
import 'package:rensi_iptv/services/assistant/assistant_tools.dart';
import 'package:rensi_iptv/services/assistant/openai_compatible_provider.dart';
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

  late final AssistantSession session = AssistantSession(
    toolbox: AssistantToolbox(host: host),
    context: () => AssistantContext(
      languageName: _languageName(_locale()),
      isTv: ResponsiveHelper.isTelevisionDevice,
    ),
    providerFor: OpenAiCompatibleProvider.new,
    onOrder: logOrder,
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
  int _askedDay = 0;

  /// Peticiones hechas hoy.
  int get askedToday {
    final now = DateTime.now();
    return now.year * 400 + now.month * 31 + now.day == _askedDay ? _asked : 0;
  }

  /// Cuenta las peticiones del día en el registro de diagnóstico: cuántas,
  /// no cuáles.
  void countQuestion() {
    final now = DateTime.now();
    final day = now.year * 400 + now.month * 31 + now.day;
    if (day != _askedDay) {
      _askedDay = day;
      _asked = 0;
    }
    _asked++;
    DiagnosticLog.instance.info('asistente', 'peticiones hoy: $_asked');
    changes.value++;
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
