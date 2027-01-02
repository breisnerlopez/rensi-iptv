import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/live/live_rules.dart';
import 'package:rensi_iptv/services/parental_categories.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/utils/adult_content.dart';
import 'package:rensi_iptv/widgets/player/player_category_gate.dart';

/// ¿Es [item] de los que no se enseñan sin más? Categoría oculta o con PIN,
/// canal con candado o contenido para adultos (aunque la sesión esté
/// desbloqueada ahora). De él no se guarda nada que no herede esa protección:
/// ni grabaciones sin marca ni índices del arranque rápido.
///
/// La categoría es la misma clave con la que el catálogo y las fichas ocultan o
/// piden el PIN ([categoryIdOf]): el identificador tal cual, sin el tipo. Si un
/// canal y una película comparten número, comparten también la protección,
/// igual que en el resto de la app.
Future<bool> isPrivateContent(ContentItem item) async {
  final category = categoryIdOf(item) ?? await _seriesCategory(item);
  if (category != null &&
      (PlayerCategoryGate.protectedOf?.call(category) ?? false)) {
    return true;
  }
  if (isAdultTitle(item.name) || isAdultCategory(item.m3uItem?.groupTitle)) {
    return true;
  }
  try {
    return await LiveRules.hasLock(AppState.currentPlaylist?.id, item);
  } catch (_) {
    return false;
  }
}

/// Un episodio de Xtream no lleva su serie, solo su número: la categoría está
/// en la base (como al retomarlo desde «Continuar viendo»).
Future<String?> _seriesCategory(ContentItem item) async {
  final playlistId = AppState.currentPlaylist?.id;
  final seriesId = item.seriesId;
  if (item.contentType != ContentType.series ||
      seriesId == null ||
      playlistId == null) {
    return null;
  }
  try {
    final series =
        await getIt<AppDatabase>().findSeriesById(seriesId, playlistId);
    return series?.categoryId;
  } catch (_) {
    return null;
  }
}
