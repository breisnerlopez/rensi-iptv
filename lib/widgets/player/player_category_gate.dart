import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';

enum CategoryAccess {
  open,

  /// Se ve, pero para entrar hay que pasar por [PlayerCategoryGate.unlock].
  locked,

  /// No se enseña ni se llega a ella cambiando de canal.
  hidden,
}

/// Control parental dentro del reproductor. El módulo parental conecta las dos
/// funciones al arrancar; sin conectar, todo está permitido.
abstract final class PlayerCategoryGate {
  /// Estado de una categoría de canales AHORA (con la sesión desbloqueada, las
  /// bloqueadas son `open`). Se llama por canal: que no lea de disco.
  static CategoryAccess Function(String categoryId)? accessOf;

  /// ¿Está protegida esa categoría (oculta o con PIN), AUNQUE la sesión esté
  /// desbloqueada ahora? Lo que se guarde de ella hereda la protección.
  static bool Function(String categoryId)? protectedOf;

  /// Pide el PIN. Verdadero si se puede pasar.
  static Future<bool> Function(BuildContext context, String categoryId)? unlock;

  /// Última categoría en la que se entró con permiso: dentro de ella no se
  /// vuelve a preguntar, ni al abrir la lista ni al cambiar de canal.
  static String? _entered;

  static String? categoryOf(ContentItem item) =>
      item.liveStream?.categoryId ?? item.m3uItem?.categoryId;

  static CategoryAccess access(String? categoryId) =>
      categoryId == null || categoryId == _entered
          ? CategoryAccess.open
          : accessOf?.call(categoryId) ?? CategoryAccess.open;

  static bool shows(ContentItem item) =>
      access(categoryOf(item)) != CategoryAccess.hidden;

  /// El reproductor se abrió, o cambió de canal, con permiso ya comprobado.
  /// Abrirlo NO pregunta: quien lo abra (búsqueda, favoritos, «Continuar
  /// viendo»…) tiene que pedir el PIN antes.
  static void enter(String? categoryId) => _entered = categoryId;

  /// Pide permiso si hace falta. Una categoría oculta nunca lo da; si falla la
  /// pregunta, tampoco.
  static Future<bool> request(BuildContext context, String? categoryId) async {
    switch (access(categoryId)) {
      case CategoryAccess.hidden:
        return false;
      case CategoryAccess.locked:
        try {
          if (!(await unlock?.call(context, categoryId!) ?? false)) return false;
        } catch (e) {
          // Sin respuesta no hay permiso, pero se puede volver a pedir.
          debugPrint('control parental: no se pudo pedir el PIN: ${e.runtimeType}');
          return false;
        }
      case CategoryAccess.open:
        break;
    }
    enter(categoryId);
    return true;
  }
}
