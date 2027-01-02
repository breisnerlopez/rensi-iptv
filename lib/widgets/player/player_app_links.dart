import 'package:rensi_iptv/input/builtin_actions.dart';
import 'package:rensi_iptv/input/remote_context.dart';
import 'package:rensi_iptv/input/rensi_action.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';
import 'package:rensi_iptv/widgets/player/controls/player_controls_delegate.dart';
import 'package:rensi_iptv/widgets/player/controls/player_links.dart';
import 'package:rensi_iptv/widgets/player/player_category_gate.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Une el reproductor con el resto de la app: control parental y secciones.
abstract final class PlayerAppLinks {
  /// Antes de `runApp`: hasta entonces el reproductor no pregunta nada.
  static Future<void> install() async {
    final prefs = await SharedPreferences.getInstance();
    final hidden = _CategorySet(prefs, 'hidden_categories');
    final locked = _CategorySet(prefs, 'locked_categories');
    PlayerCategoryGate.accessOf = (id) => hidden.contains(id)
        ? CategoryAccess.hidden
        : locked.contains(id) && !ParentalService.instance.isUnlocked
            ? CategoryAccess.locked
            : CategoryAccess.open;
    PlayerCategoryGate.protectedOf =
        (id) => hidden.contains(id) || locked.contains(id);
    PlayerCategoryGate.unlock = (context, _) => showParentalPinDialog(context);
    PlayerLinks.openSection = (to) {
      AppNavigation.openSection(switch (to) {
        PlayerDestination.live ||
        PlayerDestination.lastChannel => AppSection.live,
        PlayerDestination.movies => AppSection.movies,
        PlayerDestination.series => AppSection.series,
        PlayerDestination.search => null,
      });
      // Encima de En vivo: si aún no hay último canal, ahí se queda.
      if (to == PlayerDestination.lastChannel) {
        builtinActions[RensiAction.lastLiveChannel]!
            .run(const RemoteContextInfo(RemoteContext.navigation));
      }
    };
  }
}

/// Lista de categorías guardada. Se pregunta una vez por canal: el conjunto solo
/// se rehace cuando SharedPreferences tiene otra lista en memoria.
class _CategorySet {
  _CategorySet(this._prefs, this._key);
  final SharedPreferences _prefs;
  final String _key;
  Object? _source;
  Set<Object?> _ids = const {};

  bool contains(String id) {
    final now = _prefs.get(_key);
    if (!identical(now, _source)) {
      _source = now;
      _ids = now is List ? now.toSet() : const {};
    }
    return _ids.contains(id);
  }
}
