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

  /// Solo para pruebas.
  static void reset() {
    _stack.clear();
    fallback = null;
  }
}

abstract final class TextCommands {
  /// Qué campo hay: `{field, label?, kind?, secret?, value?, max?}`.
  static const state = 'text.state';

  /// Sustituye el texto del campo: `{value}` → `{value}` (lo que quedó).
  static const set = 'text.set';

  /// «Intro» en el campo.
  static const submit = 'text.submit';

  static const names = [state, set, submit];
}

/// Estado del campo como viaja. De una clave no sale el contenido.
Map<String, dynamic> textStateOf(RemoteTextTarget? t) {
  if (t == null) return const {'field': false};
  final max = t.maxLength;
  return {
    'field': true,
    if (_label(t.label).isNotEmpty) 'label': _label(t.label),
    'kind': t.kind.name,
    if (t.secret) 'secret': true,
    if (!t.secret) 'value': _clip(t.read(), max),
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

List<AppCommand> textCommands(RemoteTextTarget? Function() current) => [
      AppCommand(
        name: TextCommands.state,
        roles: CommandRoles.everyone,
        mutates: false,
        run: (c, _) => CommandResult.ok(textStateOf(current())),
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
          if (t.secret && !_mayWriteSecret(c)) {
            return const CommandResult.error(CompanionCode.secret);
          }
          // Sin saltos ni caracteres de control: es un campo de una línea.
          final value = _clip(
              wireString(a['value'])
                  .replaceAll(RegExp(r'[\u0000-\u001F\u007F]'), ' '),
              t.maxLength);
          t.write(value, from: c.deviceName);
          return CommandResult.ok(t.secret ? const {} : {'value': t.read()});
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
          if (t.secret && !_mayWriteSecret(c)) {
            return const CommandResult.error(CompanionCode.secret);
          }
          submit();
          return const CommandResult.ok();
        },
      ),
    ];
