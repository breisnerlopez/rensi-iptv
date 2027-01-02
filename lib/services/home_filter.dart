import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/all_category_sentinel.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/category_view_model.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/discovery/discovery_library.dart';
import 'package:rensi_iptv/services/live/live_rules.dart';
import 'package:rensi_iptv/services/parental_categories.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';

/// Qué puede asomar en el Inicio, que lo ve quien pase por delante. Un solo
/// filtro para tarjetas, franja y fondo: lo oculto, nunca; lo bloqueado y lo de
/// adultos, solo con el PIN abierto. Quien no tiene PIN no tiene con qué abrirlo:
/// se ve entero (título, sinopsis y fondo) y en todas las filas, como en el
/// catálogo y su ficha. A TMDb no se le pregunta por ello nunca. Es una foto de los ajustes; el PIN se mira
/// en cada consulta.
@immutable
class HomeFilter {
  const HomeFilter._(this.hidden, this.locked, this.adult, this._hasPin, this._unlocked);

  /// Corre dentro de `flutter test` (su enlace es un `…TestWidgetsFlutterBinding`).
  static bool get _inTest {
    try {
      return '${WidgetsBinding.instance.runtimeType}'.contains('Test');
    } catch (_) {
      return false; // sin enlace: ni app ni prueba de widgets
    }
  }

  /// Una foto hecha a mano, sin base ni preferencias. Solo para pruebas: fuera
  /// de `flutter test` la aserción la rechaza (la prueba debe haber llamado a
  /// `TestWidgetsFlutterBinding.ensureInitialized()`).
  @visibleForTesting
  factory HomeFilter.debug({
    Set<String> hidden = const {},
    Set<String> locked = const {},
    Set<String> adult = const {},
    bool hasPin = false,
  }) {
    assert(_inTest,
        'HomeFilter.debug es solo para pruebas; en la app, HomeFilter.load()');
    return HomeFilter._(hidden, locked, adult, hasPin, false);
  }

  final Set<String> hidden, locked;

  /// `lista|tipo|categoría`, como en [DiscoveryScope.adult].
  final Set<String> adult;

  final bool _hasPin;

  /// Cómo estaba el PIN al leerlo: solo para saber si hay que rehacer las filas.
  final bool _unlocked;

  static DiscoveryLibrary get _library =>
      DiscoveryLibrary(getIt<AppDatabase>());

  static Future<HomeFilter> load() async => HomeFilter._(
        (await UserPreferences.getHiddenCategories()).toSet(),
        (await UserPreferences.getLockedCategories()).toSet(),
        await _library.adultCategories(),
        await _readPin(),
        ParentalService.instance.isUnlocked,
      );

  /// Si no se puede saber, se supone que lo hay.
  static Future<bool> _readPin() async {
    try {
      return await ParentalService.instance.hasPin();
    } catch (_) {
      return true;
    }
  }

  /// El PIN esconde algo ahora mismo.
  bool get _closed => _hasPin && !ParentalService.instance.isUnlocked;

  /// Lo mismo, para lo que llega de fuera y no está en el catálogo: sin
  /// categoría por la que clasificarlo, con el PIN cerrado no se nombra.
  bool get pinClosed => _closed;

  bool sameAs(HomeFilter other) =>
      _hasPin == other._hasPin &&
      _unlocked == other._unlocked &&
      setEquals(hidden, other.hidden) &&
      setEquals(locked, other.locked) &&
      setEquals(adult, other.adult);

  static String _name(ContentType type) => switch (type) {
        ContentType.liveStream => CategoryType.live.value,
        ContentType.vod => CategoryType.vod.value,
        ContentType.series => CategoryType.series.value,
      };

  bool _private(String playlistId, String categoryId, String type) =>
      locked.contains(categoryId) ||
      adult.contains('$playlistId|$type|$categoryId');

  bool _shows(String playlistId, String? categoryId, String type) =>
      categoryId == null ||
      !hidden.contains(categoryId) &&
          !(_closed && _private(playlistId, categoryId, type));

  bool shows(String playlistId, String? categoryId, ContentType type) =>
      _shows(playlistId, categoryId, _name(type));

  /// Se puede preguntar por él a TMDb: con el PIN abierto, o sin PIN, se ve aquí, pero no
  /// sale del aparato.
  bool isPublic(String playlistId, String? categoryId, ContentType type) =>
      categoryId == null ||
      !hidden.contains(categoryId) &&
          !_private(playlistId, categoryId, _name(type));

  bool isPublicItem(String playlistId, ContentItem item) =>
      isPublic(playlistId, categoryIdOf(item), item.contentType);

  /// Ids que una consulta de [type] en [playlistId] debe saltarse ahora.
  Set<String> excluded(String playlistId, ContentType type) {
    final prefix = '$playlistId|${_name(type)}|';
    return {
      ...hidden,
      if (_closed) ...[
        ...locked,
        for (final a in adult)
          if (a.startsWith(prefix)) a.substring(prefix.length),
      ],
    };
  }

  /// Los carriles de categorías; de «Todas…», solo lo que se puede enseñar.
  List<CategoryViewModel> categories(List<CategoryViewModel> all) {
    final out = <CategoryViewModel>[];
    for (final c in all) {
      final k = c.category;
      if (!isAllCategorySentinel(k.categoryId)) {
        if (_shows(k.playlistId, k.categoryId, k.type.value)) out.add(c);
        continue;
      }
      final items = [
        for (final i in c.contentItems)
          if (shows(k.playlistId, categoryIdOf(i), i.contentType)) i,
      ];
      out.add(items.length == c.contentItems.length
          ? c
          : CategoryViewModel(category: k, contentItems: items));
    }
    return out;
  }

  /// Si algo de [all] falta en el Inicio por el PIN, y no por estar oculto.
  bool pinHides(List<CategoryViewModel> all) => _closed && all.any((c) {
        final k = c.category;
        bool held(String? id, String type) =>
            id != null && !hidden.contains(id) && _private(k.playlistId, id, type);
        return isAllCategorySentinel(k.categoryId)
            ? c.contentItems
                .any((i) => held(categoryIdOf(i), _name(i.contentType)))
            : c.contentItems.isNotEmpty && held(k.categoryId, k.type.value);
      });

  /// Un favorito de [playlistId]. Los canales también se ocultan y se bloquean
  /// de uno en uno.
  Future<bool> showsItem(String playlistId, ContentItem item) async {
    var category = categoryIdOf(item);
    if (category == null && item.contentType == ContentType.series) {
      category = await _library.m3uSeriesCategory(playlistId, item.id);
    }
    if (!shows(playlistId, category, item.contentType)) return false;
    if (item.contentType != ContentType.liveStream) return true;
    final rules = await LiveRules.load(playlistId);
    return !rules.isHidden(item) && !(_hasPin && rules.asksPin(item));
  }

  /// La categoría de cada fila de historial de [playlistId], por
  /// [DiscoveryLibrary.watchKey] (tipo e id). Las mismas consultas de
  /// [watched]. Para `AlmaPrivacy.mentionable`.
  Future<Map<String, String?>> categoriesOf(
          String playlistId, List<WatchHistory> rows) async =>
      rows.isEmpty ? const {} : _library.watchedCategories(playlistId, rows);

  /// Lo de «Seguir viendo» de [playlistId] que se puede enseñar.
  Future<List<WatchHistory>> watched(
      String playlistId, List<WatchHistory> rows) async {
    if (rows.isEmpty || hidden.isEmpty && locked.isEmpty && adult.isEmpty) {
      return rows;
    }
    final of = await _library.watchedCategories(playlistId, rows);
    return [
      for (final h in rows)
        if (shows(playlistId,
            of[DiscoveryLibrary.watchKey(h.contentType, h.streamId)],
            h.contentType))
          h,
    ];
  }
}
