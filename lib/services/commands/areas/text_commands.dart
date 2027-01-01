// Escribir desde el móvil en el campo que tiene el foco en la TV.
//
// El campo lo apunta la pantalla de la TV en [RemoteTextTargets] (Buscar, que
// no tiene un campo de texto de verdad, la clave del asistente, la lista…). Si
// ninguna pantalla apuntó uno, vale el campo de texto con el foco
// ([RemoteTextTargets.fallback], que pone la app).
//
// El móvil manda SIEMPRE el texto entero, no la tecla: una orden perdida o
// repetida no descuadra lo escrito.
//
// Dart puro (sin Flutter).
import 'dart:async';

import '../../cast/cast_handoff.dart' show HandoffCode;
import '../../cast/cast_protocol_v2.dart';
import '../app_commands.dart';
import 'companion_commands.dart' show CompanionCode;

/// Qué teclado conviene en el móvil.
enum RemoteTextKind { text, search, number, url }

/// Un campo de la TV en el que se puede escribir desde fuera.
class RemoteTextTarget {
  const RemoteTextTarget({
    required this.read,
    required this.write,
    this.submit,
    this.label = '',
    this.kind = RemoteTextKind.text,
    this.secret = false,
    this.maxLength,
    this.identity,
    this.echo = false,
  });

  /// El texto que tiene ahora.
  final String Function() read;

  /// Sustituye el texto entero. [from] es el nombre del aparato que escribe,
  /// para decirlo en pantalla («Escribiendo desde…»); '' si no se sabe.
  final void Function(String value, {required String from}) write;

  /// «Intro» (buscar, aceptar). null = el campo no tiene.
  final void Function()? submit;

  /// Rótulo del campo, ya traducido por la TV («Buscar», «Clave»). Es dato del
  /// campo, no una frase de la orden.
  final String label;
  final RemoteTextKind kind;

  /// Es una clave: su contenido nunca se devuelve, y solo se escribe por el
  /// canal cifrado.
  final bool secret;
  final int? maxLength;

  /// El contenido del campo puede contarse a quien escribe. Nace en false:
  /// nunca sale lo que tiene, a nadie (usuario, servidor o dirección de una
  /// lista), y se escribe a ciegas. Solo la pantalla que sabe que su campo es
  /// inofensivo (Buscar) lo apunta con `echo: true`; el campo que ninguna
  /// pantalla apuntó va siempre sin eco.
  final bool echo;

  /// Qué campo es, para saber si sigue siendo el mismo tras una espera (el
  /// estado del campo, su controlador). null = este mismo objeto.
  final Object? identity;

  /// [other] apunta al mismo campo de la TV.
  bool sameFieldAs(RemoteTextTarget? other) =>
      other != null && identical(identity ?? this, other.identity ?? other);
}

/// Algo que un aparato propone pegar en el campo de la TV y que alguien
/// delante de ella tiene que aceptar con el mando.
class RemoteTextOffer {
  const RemoteTextOffer({
    required this.from,
    required this.label,
    required this.secret,
    required this.length,
    required this.preview,
  });

  /// Nombre del aparato que lo envía ('' si no se sabe).
  final String from;

  /// Rótulo del campo donde se pegaría.
  final String label;

  /// El campo es de una clave.
  final bool secret;

  /// Cuántos caracteres tiene lo enviado.
  final int length;

  /// Lo enviado, para enseñarlo en la pregunta. Vacío si el campo es de una
  /// clave: una clave no se pinta ni para confirmarla.
  final String preview;
}

/// Preguntas que solo se contestan delante de la TV, con su mando («¿Recibir
/// la configuración?», «¿Pegar lo enviado?», el PIN parental, un código).
/// Mientras haya una, nadie de fuera pulsa teclas ni escribe: `busy`.
///
/// Dos maneras de declararla: [enter]/[leave] alrededor de la pregunta, o una
/// comprobación en [checks] (la app añade «hay un diálogo encima»).
abstract final class TvOnlyPrompts {
  static final Map<Object, ({String reason, bool screen, bool allowsText})>
      _open = {};

  /// Comprobaciones de la app: true = hay una pregunta en pantalla.
  static final List<bool Function()> checks = [];

  /// Las ventanas emergentes que SÍ se recorren desde fuera (las apunta
  /// `RemoteNavigable`): paneles que ni conceden ni destruyen nada. Todo lo
  /// emergente que no esté aquí es una pregunta.
  static final Set<Object> navigable = {};

  /// Empieza una pregunta ([reason], para el registro). Devuelve el asa con
  /// la que cerrarla.
  static Object enter(String reason) {
    final handle = Object();
    _open[handle] = (reason: reason, screen: false, allowsText: false);
    return handle;
  }

  /// Una PANTALLA que solo se maneja delante de la TV (conectar el móvil,
  /// control parental, alta de listas): mientras esté puesta, de fuera no
  /// llega ninguna tecla salvo «atrás», que solo sirve para salir de ella.
  /// [allowsText]: se puede escribir desde fuera en el campo que enfocó quien
  /// está delante (un formulario), pero no enviarlo.
  static Object enterScreen(String reason, {bool allowsText = false}) {
    final handle = Object();
    _open[handle] = (reason: reason, screen: true, allowsText: allowsText);
    return handle;
  }

  static void leave(Object handle) => _open.remove(handle);

  static bool get _checked {
    for (final check in checks.toList()) {
      try {
        if (check()) return true;
      } catch (_) {
        // Si no se puede saber, se supone que sí: mejor negar una tecla.
        return true;
      }
    }
    return false;
  }

  /// Hay una pregunta abierta o una pantalla solo de la TV puesta.
  static bool get active => _open.isNotEmpty || _checked;

  /// Una tecla de fuera no pasa. [back]: es «atrás», lo único que se deja
  /// pasar en una pantalla solo de la TV (nunca en una pregunta).
  static bool blocksKey({required bool back}) {
    if (!back) return active;
    return _open.values.any((e) => !e.screen) || _checked;
  }

  /// No se puede escribir desde fuera.
  static bool get blocksText =>
      _open.values.any((e) => !e.allowsText) || _checked;

  /// Por qué está cerrado ahora (para pruebas y registro).
  static List<String> get reasons =>
      [for (final e in _open.values) e.reason];

  /// Solo para pruebas.
  static void reset() {
    _open.clear();
    checks.clear();
    navigable.clear();
  }
}

/// Los campos apuntados por las pantallas de la TV. Manda el último apuntado.
///
/// Uso desde una pantalla:
/// ```dart
/// final handle = RemoteTextTargets.push(RemoteTextTarget(...)); // al enfocar
/// RemoteTextTargets.remove(handle);                       // al desenfocar
/// ```
abstract final class RemoteTextTargets {
  static final List<(Object, RemoteTextTarget)> _stack = [];
  static final _changes = StreamController<void>.broadcast();

  /// El campo con el foco cuando ninguna pantalla apuntó uno. Lo pone la app.
  static RemoteTextTarget? Function()? fallback;

  /// Apunta [target] como el campo en el que se escribe. Devuelve el asa con
  /// la que quitarlo.
  static Object push(RemoteTextTarget target) {
    final handle = Object();
    _stack.add((handle, target));
    notifyChanged();
    return handle;
  }

  /// Quita el campo apuntado con [handle]. Sin efecto si ya no está.
  static void remove(Object handle) {
    final before = _stack.length;
    _stack.removeWhere((e) => identical(e.$1, handle));
    if (_stack.length != before) notifyChanged();
  }

  /// El campo en el que se escribiría ahora, o null.
  static RemoteTextTarget? get current =>
      _stack.isNotEmpty ? _stack.last.$2 : fallback?.call();

  /// Cambió el campo apuntado o lo que tiene escrito desde la TV.
  static Stream<void> get changes => _changes.stream;

  /// Avisa de que lo escrito cambió en la TV (con el mando).
  static void notifyChanged() {
    if (!_changes.isClosed) _changes.add(null);
  }

  /// Pregunta en la pantalla de la TV «¿Pegar lo enviado desde {from}?» y
  /// contesta true si se acepta con el mando. La pone la pantalla de la TV;
  /// sin ella `text.offer` contesta `unsupported`. Debe cerrar su pregunta si
  /// el futuro de [RemoteTextOffer] se abandona (ver [offerTimeout]).
  static Future<bool> Function(RemoteTextOffer offer)? confirmOffer;

  /// Cuánto se espera la respuesta delante de la TV.
  static Duration offerTimeout = const Duration(seconds: 60);

  /// Se retiró la pregunta en curso (venció o el campo cambió): la pantalla
  /// que la pinta debe quitarla.
  static Stream<void> get offerWithdrawn => _withdrawn.stream;
  static final _withdrawn = StreamController<void>.broadcast();

  /// Solo para pruebas.
  static void reset() {
    _stack.clear();
    fallback = null;
    confirmOffer = null;
    offerTimeout = const Duration(seconds: 60);
  }
}

abstract final class TextCommands {
  /// Qué campo hay: `{field, label?, kind?, secret?, echo?, value?, max?}`.
  /// `value` solo si el campo tiene eco y quien pregunta puede verlo.
  static const state = 'text.state';

  /// Sustituye el texto del campo: `{value}` → `{len}` (cuánto quedó, tras
  /// recortar). Lo escrito no vuelve: la respuesta no dice nada de ello.
  static const set = 'text.set';

  /// «Intro» en el campo.
  static const submit = 'text.submit';

  /// Propone pegar `{value}` en el campo; alguien lo acepta con el mando
  /// delante de la TV. → `{code: accepted}`; errores `rejected`, `timeout`,
  /// `no_field`, `busy`, `unsupported`. Es la manera de pegar una clave desde
  /// una puerta sin emparejar (la página web).
  static const offer = 'text.offer';

  /// [offer] aceptado.
  static const accepted = 'accepted';

  static const names = [state, set, submit, offer];
}

/// A [role] se le puede contar lo que tiene [t]: nunca una clave ni un campo
/// sin eco; a un aparato emparejado, lo demás; a la página, la visita y el
/// asistente, solo lo que se está buscando.
bool textEchoes(RemoteTextTarget t, CommandRole role) =>
    !t.secret &&
    t.echo &&
    (CommandRoles.devices.contains(role) || t.kind == RemoteTextKind.search);

/// Estado del campo como viaja para [role]. El contenido solo sale si
/// [textEchoes].
Map<String, dynamic> textStateOf(RemoteTextTarget? t, CommandRole role) {
  if (t == null) return const {'field': false};
  final max = t.maxLength;
  final echoes = textEchoes(t, role);
  return {
    'field': true,
    if (_label(t.label).isNotEmpty) 'label': _label(t.label),
    'kind': t.kind.name,
    if (t.secret) 'secret': true,
    if (!echoes && !t.secret) 'echo': false,
    if (echoes) 'value': _clip(t.read(), max),
    if (max != null && max > 0) 'max': max,
    if (t.submit != null) 'submit': true,
  };
}

String _label(String s) {
  final l = s.trim();
  if (l.contains('://')) return '';
  return l.length > 80 ? l.substring(0, 80) : l;
}

String _clip(String s, int? max) {
  final limit = max != null && max > 0 && max < 4096 ? max : 4096;
  if (s.length <= limit) return s;
  // Sin partir un par sustituto (un emoji) por la mitad.
  var end = limit;
  final unit = s.codeUnitAt(end - 1);
  if (unit >= 0xD800 && unit <= 0xDBFF) end--;
  return s.substring(0, end);
}

/// Por una puerta sin cifrar (web, invitado) no se escriben claves.
bool _mayWriteSecret(CommandContext c) =>
    CommandRoles.devices.contains(c.role);

String _oneLine(String raw, int? max) => _clip(
    raw.replaceAll(RegExp(r'[\u0000-\u001F\u007F]'), ' '), max);

List<AppCommand> textCommands(RemoteTextTarget? Function() current) {
  // Una pregunta en pantalla a la vez, venga de quien venga.
  var offering = false;
  return [
      AppCommand(
        name: TextCommands.offer,
        roles: CommandRoles.everyone,
        args: const {
          'value': CommandArg(ArgType.string, required: true),
        },
        run: (c, a) async {
          final t = current();
          if (t == null) {
            return const CommandResult.error(CompanionCode.noField);
          }
          final ask = RemoteTextTargets.confirmOffer;
          if (ask == null) {
            return const CommandResult.error(HandoffCode.unsupported);
          }
          final value = _oneLine(wireString(a['value']), t.maxLength);
          if (value.trim().isEmpty) {
            return const CommandResult.error(CommandError.bad);
          }
          // En un formulario solo de la TV sí: lo acepta quien está delante.
          if (offering || TvOnlyPrompts.blocksText) {
            return const CommandResult.error(HandoffCode.busy);
          }
          offering = true;
          // Mientras se pregunta, nadie de fuera pulsa OK por el que está
          // delante de la TV.
          final prompt = TvOnlyPrompts.enter('text.offer');
          try {
            bool? yes;
            try {
              yes = await ask(RemoteTextOffer(
                from: c.deviceName,
                label: _label(t.label),
                secret: t.secret,
                length: value.length,
                preview: t.secret ? '' : value,
              )).timeout(RemoteTextTargets.offerTimeout);
            } on TimeoutException {
              RemoteTextTargets._withdrawn.add(null);
              return const CommandResult.error(HandoffCode.timeout);
            } catch (_) {
              yes = false;
            }
            if (!yes) return const CommandResult.error(HandoffCode.rejected);
            // Mientras se preguntaba pudo cambiar el foco: lo aceptado era
            // para AQUEL campo, no para el que haya ahora.
            final now = current();
            if (now == null || !now.sameFieldAs(t)) {
              return const CommandResult.error(CompanionCode.noField);
            }
            now.write(value, from: c.deviceName);
            // Ni de un campo corriente vuelve lo pegado: no hace falta.
            return const CommandResult.ok({'code': TextCommands.accepted});
          } finally {
            TvOnlyPrompts.leave(prompt);
            offering = false;
          }
        },
      ),
      AppCommand(
        name: TextCommands.state,
        roles: CommandRoles.everyone,
        mutates: false,
        run: (c, _) => CommandResult.ok(textStateOf(current(), c.role)),
      ),
      AppCommand(
        name: TextCommands.set,
        roles: CommandRoles.everyone,
        args: const {
          'value': CommandArg(ArgType.string, required: true),
        },
        run: (c, a) {
          final t = current();
          if (t == null) {
            return const CommandResult.error(CompanionCode.noField);
          }
          if (TvOnlyPrompts.blocksText) {
            return const CommandResult.error(HandoffCode.busy);
          }
          if (t.secret && !_mayWriteSecret(c)) {
            return const CommandResult.error(CompanionCode.secret);
          }
          // Sin saltos ni caracteres de control: es un campo de una línea.
          final value = _oneLine(wireString(a['value']), t.maxLength);
          t.write(value, from: c.deviceName);
          // Lo escrito no vuelve, ni de un campo corriente: la respuesta es
          // la misma se escriba lo que se escriba.
          return CommandResult.ok({'len': value.length});
        },
      ),
      AppCommand(
        name: TextCommands.submit,
        roles: CommandRoles.everyone,
        run: (c, _) {
          final t = current();
          final submit = t?.submit;
          if (t == null || submit == null) {
            return const CommandResult.error(CompanionCode.noField);
          }
          if (TvOnlyPrompts.active) {
            return const CommandResult.error(HandoffCode.busy);
          }
          if (t.secret && !_mayWriteSecret(c)) {
            return const CommandResult.error(CompanionCode.secret);
          }
          submit();
          return const CommandResult.ok();
        },
      ),
    ];
}
