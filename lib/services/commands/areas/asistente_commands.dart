// Las órdenes del asistente, en el registro común (`AppCommands`): lo que el
// modelo pide pasa por la misma puerta que lo que piden otra TV o el móvil
// —papel, bloqueo de la app, preguntas que solo se contestan delante de la
// TV y la barrera de direcciones y credenciales—, con el papel `assistant`.
import 'dart:convert';

import '../../assistant/assistant_tools.dart';
import '../app_commands.dart';
import '../tv_only_prompts.dart';

abstract final class AssistantCommands {
  static const prefix = 'assistant.';

  /// `assistant.search_catalog`, `assistant.play`…: una por orden del
  /// asistente ([AssistantToolbox.levels]).
  static String nameOf(String tool) => '$prefix$tool';

  static List<String> get names =>
      [for (final tool in AssistantToolbox.levels.keys) nameOf(tool)];

  /// Quién las puede pedir: solo el asistente, que corre dentro de la app.
  /// Ni otra TV, ni el móvil, ni la página del navegador.
  static const roles = {CommandRole.assistant};

  /// Con qué se presenta el asistente ante el registro.
  static const context = CommandContext(role: CommandRole.assistant);
}

/// El área para `AppCommands.install`.
CommandArea assistantArea(AssistantToolbox toolbox) =>
    CommandArea(AssistantCommands.names, () => assistantCommands(toolbox));

List<AppCommand> assistantCommands(AssistantToolbox toolbox) => [
      for (final MapEntry(key: tool, value: level)
          in AssistantToolbox.levels.entries)
        AppCommand(
          name: AssistantCommands.nameOf(tool),
          roles: AssistantCommands.roles,
          mutates: level != CommandLevel.read,
          // Todo lo que abre, cambia o borra cede ante una pregunta que solo
          // se contesta con el mando («¿Recibir la configuración?», el código
          // de emparejar, el PIN): el asistente no actúa por detrás de ella.
          yieldsToPrompts: level != CommandLevel.read,
          run: (_, args) async {
            // Lo que la app pregunte por esta orden (el PIN de un título
            // protegido, una confirmación) es solo-TV.
            final ran = await TvOnlyPrompts.originate(
                () => toolbox.run(tool, jsonEncode(args)));
            // Se tapa ANTES de que el resultado llegue a la última barrera
            // del registro: un título del proveedor con una dirección pegada
            // («Duna http://anuncio…») sale limpio y la orden sirve, en vez
            // de tacharse entera. Los datos de acceso los tapa además
            // `AssistantToolbox.forModel` antes de ir al modelo.
            final outcome = ToolOutcome(
              (AssistantToolbox.scrubDeep(ran.result, const [])
                      as Map<Object?, Object?>)
                  .cast<String, Object?>(),
              cards: ran.cards,
              done: ran.done,
            );
            toolbox.lastOutcome = outcome;
            final data = Map<String, dynamic>.from(outcome.result);
            final error = data.remove('error');
            return error is String
                ? CommandResult.error(error, data)
                : CommandResult.ok(data);
          },
        ),
    ];

/// Ejecuta una orden del modelo POR el registro. Devuelve lo mismo que
/// [AssistantToolbox.run] (con sus tarjetas y su «lo hice»), salvo que el
/// registro la frene: entonces, su código y nada más.
Future<ToolOutcome> runAssistantOrder(
  AssistantToolbox toolbox,
  String name,
  String rawArguments, {
  AppCommands? registry,
}) async {
  final Map<String, dynamic> args;
  try {
    final decoded =
        jsonDecode(rawArguments.trim().isEmpty ? '{}' : rawArguments);
    if (decoded is! Map) return toolbox.run(name, rawArguments);
    args = decoded.cast<String, dynamic>();
  } catch (_) {
    // Argumentos ilegibles: la propia orden lo dice, sin hacer nada.
    return toolbox.run(name, rawArguments);
  }
  if (!AssistantToolbox.levels.containsKey(name)) {
    return ToolOutcome.error('unknown_tool');
  }
  toolbox.lastOutcome = null;
  final result = await (registry ?? AppCommands.instance)
      .dispatch(AssistantCommands.context, AssistantCommands.nameOf(name), args);
  final outcome = toolbox.lastOutcome;
  toolbox.lastOutcome = null;
  final stopped = switch (result.error) {
    CommandError.locked => ToolOutcome.error('parental_lock'),
    CommandError.busy => ToolOutcome.error('busy', const {
        'hint': 'a question is open on the TV and only the remote can answer '
            'it; tell the user to answer it first. Do not retry',
      }),
    CommandError.unknown ||
    CommandError.forbidden ||
    CommandError.off =>
      ToolOutcome.error('unavailable'),
    _ => null,
  };
  if (stopped != null && outcome == null) return stopped;
  if (outcome == null) return ToolOutcome.error('failed');
  final struck = result.error == CommandError.failed &&
      outcome.result['error'] != CommandError.failed;
  if (!struck) return outcome;
  // La orden corrió y la última barrera del registro tachó su resultado:
  // llevaba algo con pinta de dirección o credencial que el tapado de antes
  // no reconoce (una dirección codificada, un dato de acceso en una ruta).
  // Eso no sale de aquí; pero lo HECHO, hecho está, y no se cuenta como
  // fallo: el modelo reintentaría un «reproducir» que ya suena y la pantalla
  // perdería su tarjeta.
  if (outcome.isError) return ToolOutcome.error('failed');
  final hub = registry ?? AppCommands.instance;
  final sealed = _seal(outcome.result, hub.leaks);
  if (sealed is Map<String, Object?> && !hub.leaks(sealed)) {
    return ToolOutcome(sealed, cards: outcome.cards, done: outcome.done);
  }
  if (AssistantToolbox.levels[name] == CommandLevel.read) {
    return ToolOutcome.error('failed'); // no hizo nada: se puede repetir
  }
  return ToolOutcome(const {
    'ok': true,
    'note': 'done; the details are withheld. Do not retry',
  }, cards: outcome.cards, done: outcome.done);
}

/// [value] con cada texto que la barrera no dejaría salir cambiado, entero,
/// por «[…]». Conserva la forma: lo demás sigue sirviendo.
Object? _seal(Object? value, bool Function(Map<String, dynamic>) leaks) =>
    switch (value) {
      final String s => leaks({'v': s}) ? '[…]' : s,
      final Map<Object?, Object?> m => <String, Object?>{
          for (final e in m.entries) '${e.key}': _seal(e.value, leaks),
        },
      final Iterable<Object?> l => [for (final v in l) _seal(v, leaks)],
      _ => value,
    };
