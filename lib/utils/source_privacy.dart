import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Qué puede salir del aparato sin cifrar.
///
/// La dirección de un vídeo, de una carátula o de una guía puede llevar dentro
/// el usuario y la clave, y no siempre se puede saber cuáles son: una lista
/// cargada de un archivo o por un enlace corto no los enseña. Por eso no se
/// buscan claves: sin cifrar no sale NINGUNA dirección que venga de una fuente.
/// Lo que la necesita viaja con su huella, y el aparato de destino la busca en
/// su propio catálogo.
abstract final class SourcePrivacy {
  /// Marca una referencia dentro de una copia.
  static const referencePrefix = 'm3u-ref:';

  static final _address = RegExp(
      r'(?::|%3a)(?:/|\\/|%2f){2}|^\s*//|^[^/\s]+\.[^/\s]+/\S+/\S+',
      caseSensitive: false);

  /// Carátulas de TMDb: son públicas y no vienen de la fuente.
  static final _public = RegExp(
      r'^https?://image\.tmdb\.org/t/p/\w+/[\w-]+\.(?:jpe?g|png|svg|webp)$');

  static final _email = RegExp(r'[^\s@"/<>:]+@[^\s@"/<>:]+\.[a-z]{2,}',
      caseSensitive: false);

  /// Un correo dice de quién es la cuenta.
  static bool hasEmail(String text) => _email.hasMatch(text);

  static bool hasAddress(String text) => _address.hasMatch(text);

  /// [text], o null si lleva una dirección.
  static String? text(String? text) =>
      text == null || hasAddress(text) ? null : text;

  /// El nombre de una lista: sin ponérselo, algunas se llaman como su dirección.
  /// O como la cuenta: [username] es la clave de algunos proveedores.
  static String openName(String name, {String? username}) {
    final open = text(name);
    if (open == null ||
        hasEmail(open) ||
        (username != null && username.length > 3 && open.contains(username))) {
      return 'IPTV';
    }
    return open;
  }

  /// [image], o null si no es una carátula pública.
  static String? image(String? image) =>
      image != null && _public.hasMatch(image) ? image : null;

  static final _plainId = RegExp(r'^[\w.:|-]*$');

  /// Un identificador tal cual o, si es una dirección, su huella.
  static String mark(String id) => id.startsWith(referencePrefix)
      ? id.substring(referencePrefix.length)
      : _plainId.hasMatch(id)
          ? id
          : sha256
              .convert(utf8.encode(jsonEncode([id])))
              .toString()
              .substring(0, 16);

  /// Como [mark], pero reconocible después en la base de datos.
  static String reference(String id) =>
      id.startsWith(referencePrefix) || _plainId.hasMatch(id)
          ? id
          : '$referencePrefix${mark(id)}';

  static bool isReference(String? id) =>
      id != null && id.startsWith(referencePrefix);

  /// Un ajuste sin sus direcciones, o null si no queda nada que guardar. De una
  /// lista se quitan solo los elementos que las llevan.
  static Object? setting(Object value) {
    if (value is List) {
      return [
        for (final v in value)
          if (v is! String || _onlyPublic(v)) v,
      ];
    }
    return value is String && !_onlyPublic(value) ? null : value;
  }

  static final _publicInside = RegExp(
      r'https?://image\.tmdb\.org/t/p/\w+/[\w-]+\.(?:jpe?g|png|svg|webp)(?![^"\\\s])');

  static bool _onlyPublic(String text) =>
      !hasEmail(text) && !hasAddress(text.replaceAll(_publicInside, ''));
}
