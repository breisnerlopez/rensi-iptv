import 'package:flutter/foundation.dart' show immutable;
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/parental_service.dart';

/// Categoría de [item]; null si no se sabe.
String? categoryIdOf(ContentItem item) =>
    item.liveStream?.categoryId ??
    item.vodStream?.categoryId ??
    item.seriesStream?.categoryId ??
    item.m3uItem?.categoryId;

/// Qué categorías están ocultas y cuáles piden el PIN, leído una vez para
/// filtrar una lista entera (el selector y el zapping del reproductor).
///
/// Lo oculto no se enseña; lo bloqueado se enseña y pide el PIN al elegirlo
/// (`parentalAllowsContent`), y el zapping se lo salta.
@immutable
class ParentalCategories {
  const ParentalCategories({this.hidden = const {}, this.locked = const {}});

  final Set<String> hidden, locked;

  static Future<ParentalCategories> load() async => ParentalCategories(
        hidden: (await UserPreferences.getHiddenCategories()).toSet(),
        // Sin PIN, el candado no cierra nada.
        locked: await ParentalService.instance.hasPin()
            ? (await UserPreferences.getLockedCategories()).toSet()
            : const {},
      );

  bool shows(String? categoryId) => !hidden.contains(categoryId);

  /// Pide el PIN ahora mismo (el plazo tras darlo cuenta).
  bool asks(String? categoryId) =>
      locked.contains(categoryId) && !ParentalService.instance.isUnlocked;

  List<Category> shownCategories(Iterable<Category> all) =>
      [for (final c in all) if (shows(c.categoryId)) c];

  List<ContentItem> shownItems(Iterable<ContentItem> all) =>
      [for (final i in all) if (shows(categoryIdOf(i))) i];

  /// Se puede poner sin preguntar nada: ni oculto ni pendiente de PIN.
  bool playsNow(ContentItem item) {
    final id = categoryIdOf(item);
    return shows(id) && !asks(id);
  }

  /// Siguiente posición de [queue] a la que se puede saltar desde [from] en
  /// el sentido [step] (±1), dando la vuelta. Null si no hay ninguna.
  int? nextPlayable(List<ContentItem> queue, int from, int step) {
    for (var n = 1; n < queue.length; n++) {
      final i = (from + step * n) % queue.length;
      if (playsNow(queue[i])) return i;
    }
    return null;
  }
}
