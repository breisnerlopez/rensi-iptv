import 'package:rensi_iptv/services/groups/group_crypto.dart';

/// El enlace de invitación: una página web pública que enseña el código y
/// ofrece abrir la app. La publica quien distribuye la app; sin ella no hay
/// enlace y se comparte solo el código.
///
/// El código viaja en el fragmento (`#K7QM2XRD`): el navegador no lo manda al
/// servidor y no queda en ningún registro.
class GroupInviteLinks {
  const GroupInviteLinks([this.base = _fromBuild]);

  /// Dirección `https` de la página, sin fragmento. Vacía = no hay página.
  final String base;

  static const _fromBuild = String.fromEnvironment('GRUPOS_INVITE_URL');

  /// El que usan las pantallas. Sustituible en los tests.
  static GroupInviteLinks current = const GroupInviteLinks();

  bool get available => linkFor('00000000') != null;

  /// El enlace para [code]; null si no hay página publicada.
  Uri? linkFor(String code) {
    final uri = Uri.tryParse(base.trim());
    if (uri == null || !uri.isScheme('https') || uri.host.isEmpty) return null;
    return uri.replace(fragment: code);
  }

  /// El código que hay en [text]: un código suelto (con o sin guion), lo que
  /// lleva un QR, un enlace de invitación o el mensaje entero que se
  /// compartió. Null si no hay ninguno.
  /// Bloques de cuatro que tiene un código.
  static const _groups = GroupCode.length ~/ 4;

  /// Un código escrito a mano: sus bloques, con un espacio o un guion entre
  /// ellos o sin nada.
  static final _loose =
      List.filled(_groups, '[0-9A-Za-z]{4}').join('[ -]?');

  static String? codeIn(String text) {
    // Entero solo si tiene forma de código: «la compra» también son
    // letras del alfabeto, y no es una invitación.
    final trimmed = text.trim();
    if (RegExp('^$_loose\$').hasMatch(trimmed) ||
        trimmed.toLowerCase().startsWith(GroupCode.qrPrefix)) {
      final whole = GroupCode.parse(trimmed);
      if (whole != null) return whole;
    }
    // El enlace primero: es lo menos ambiguo de un mensaje.
    for (final m in RegExp(r'https?://\S+').allMatches(text)) {
      final fragment = Uri.tryParse(m.group(0)!)?.fragment ?? '';
      final code = GroupCode.parse(fragment);
      if (code != null) return code;
    }
    final prefixed = RegExp(
      '${RegExp.escape(GroupCode.qrPrefix)}'
      '([0-9A-Za-z-]{${GroupCode.length},${GroupCode.length + _groups - 1}})',
      caseSensitive: false,
    ).firstMatch(text);
    if (prefixed != null) {
      final code = GroupCode.parse(prefixed.group(1)!);
      if (code != null) return code;
    }
    // Un código escrito como se enseña, en mayúsculas: XXXX-XXXX-XXXX, o todo
    // seguido. Ni una palabra cualquiera ni un trozo de una
    // dirección («…/otra-cosa») cuentan.
    for (final m in RegExp('(?<![0-9A-Za-z/.-])'
            '${List.filled(_groups, '[0-9A-Z]{4}').join('-')}'
            '(?![0-9A-Za-z-])')
        .allMatches(text)) {
      final code = GroupCode.parse(m.group(0)!);
      if (code != null) return code;
    }
    for (final m
        in RegExp('(?<![0-9A-Za-z])[0-9A-Z]{${GroupCode.length}}(?![0-9A-Za-z])')
            .allMatches(text)) {
      final code = GroupCode.parse(m.group(0)!);
      if (code != null && RegExp(r'\d').hasMatch(code)) return code;
    }
    return null;
  }
}
