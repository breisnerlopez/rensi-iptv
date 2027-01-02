import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/discovery/discovery_library.dart';
import 'package:rensi_iptv/services/home_filter.dart';
import 'package:rensi_iptv/services/live/live_rules.dart';
import 'package:rensi_iptv/services/parental_categories.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/utils/adult_content.dart';

/// El «fondo seguro»: la única regla que decide si un título se puede NOMBRAR
/// (o enseñar su carátula) fuera de su sitio habitual: saludo de Inicio,
/// «Tu año», entradas, juegos. No inventa criterio: aplica los que ya hay.
///
///  - Categoría oculta, con candado o de adultos → nunca, esté o no dado el
///    PIN. Es [HomeFilter.isPublic], la regla de «lo que puede salir del
///    aparato» (los adultos se reconocen por el nombre de la categoría,
///    `lib/utils/adult_content.dart`: las listas no traen otra marca).
///  - Título que por sí solo es de adultos ([isAdultTitle]) → nunca.
///  - Canal oculto o con candado → nunca (los mismos conjuntos que
///    [LiveRules.publishable]).
///  - Categoría desconocida o vacía (la fila ya no está en el catálogo) → no: lo que
///    no se sabe de quién es no se nombra, como en `CastPrivacy.shareable`.
///  - Sin título o sin carátula propios → no.
///  - App cerrada con PIN ([AppLock]) o sesión en incógnito en marcha → nada
///    con título ([silent]).
///
/// Es una foto: no lee preferencias ni la base, y NO se entera de lo que se
/// oculte o bloquee después. Vive lo que una carga de pantalla: se crea con
/// el [HomeFilter] de esa carga y se tira con ella; no se guarda en un campo
/// estático ni se pasa a otra pantalla. Inicio rehace su [HomeFilter] cuando
/// cambian los ajustes (`sameAs`), y con él esta regla. Quien no tenga uno
/// usa [HomeFilter.load] en su propia carga. El bloqueo de la app y el
/// incógnito sí se miran en cada consulta.
/// Los detalles de una ficha (dentro de la ficha del propio título) no pasan
/// por aquí: a la ficha ya se llegó pasando el candado.
@immutable
class AlmaPrivacy {
  const AlmaPrivacy(
    this.filter, {
    this.live,
    bool Function()? appLocked,
    bool Function()? incognito,
  })  : _appLocked = appLocked,
        _incognito = incognito;

  final HomeFilter filter;

  /// Reglas de canales de la lista activa; sin ellas, ningún canal se nombra.
  final LiveRules? live;

  final bool Function()? _appLocked;
  final bool Function()? _incognito;

  /// Ahora mismo no se dice nada con título: la app está cerrada con PIN o
  /// hay una sesión en incógnito. Se mira en cada consulta, sin oyentes.
  bool get silent =>
      (_appLocked?.call() ?? AppLock.locked.value) ||
      (_incognito?.call() ?? PlayerState.incognito.value);

  /// ¿Se puede nombrar este título?
  bool canMention({
    required String playlistId,
    required ContentType type,
    required String? categoryId,
    required String? title,
    required bool hasCover,
  }) =>
      !silent &&
      type != ContentType.liveStream &&
      _named(title, hasCover) &&
      categoryId != null &&
      categoryId.isNotEmpty &&
      filter.isPublic(playlistId, categoryId, type);

  /// Lo mismo para un elemento del catálogo (aquí sí entran los canales, con
  /// sus reglas propias).
  bool canMentionItem(String playlistId, ContentItem item,
      {required bool hasCover}) {
    if (silent || !_named(item.name, hasCover)) return false;
    final category = categoryIdOf(item);
    if (category == null ||
        category.isEmpty ||
        !filter.isPublic(playlistId, category, item.contentType)) {
      return false;
    }
    if (item.contentType != ContentType.liveStream) return true;
    final rules = live;
    return rules != null && !rules.isHidden(item) && !rules.isLocked(item);
  }

  /// De [rows] (historial de [playlistId]), las que se pueden nombrar.
  /// [categoryOf] es `await filter.categoriesOf(playlistId, rows)`: la
  /// categoría de cada fila por tipo e id ([DiscoveryLibrary.watchKey]); lo
  /// que no esté en el mapa no sale.
  List<WatchHistory> mentionable(String playlistId,
          Iterable<WatchHistory> rows, Map<String, String?> categoryOf) =>
      [
        for (final h in rows)
          if (h.playlistId == playlistId &&
              canMention(
                playlistId: playlistId,
                type: h.contentType,
                categoryId: categoryOf[
                    DiscoveryLibrary.watchKey(h.contentType, h.streamId)],
                title: h.title,
                hasCover: (h.imagePath ?? '').isNotEmpty,
              ))
            h,
      ];

  static bool _named(String? title, bool hasCover) =>
      hasCover &&
      title != null &&
      title.trim().isNotEmpty &&
      !isAdultTitle(title);
}
