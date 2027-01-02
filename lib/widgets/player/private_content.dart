import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/live/live_rules.dart';
import 'package:rensi_iptv/utils/adult_content.dart';
import 'package:rensi_iptv/widgets/player/player_category_gate.dart';

/// ¿Es [item] de los que no se enseñan sin más? Categoría oculta o con PIN,
/// canal con candado o contenido para adultos (aunque la sesión esté
/// desbloqueada ahora). De él no se guarda nada que no herede esa protección:
/// ni grabaciones sin marca ni índices del arranque rápido.
Future<bool> isPrivateContent(ContentItem item) async {
  final category = PlayerCategoryGate.categoryOf(item);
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
