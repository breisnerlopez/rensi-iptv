import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/services/assistant/assistant_key_relay.dart';
import 'package:rensi_iptv/services/assistant/assistant_provider.dart';
import 'package:rensi_iptv/services/assistant/assistant_tools.dart';

/// Lo que el asistente dice en pantalla. Nada de esto lo redacta el modelo.
extension AssistantTexts on AppLocalizations {
  /// El fallo, en llano. [service] es la marca («DeepSeek»).
  String assistantError(AssistantErrorKind kind, String service,
          {bool known = false}) =>
      switch (kind) {
        AssistantErrorKind.noKey =>
          known ? asi_err_no_key_here : asi_err_no_key,
        AssistantErrorKind.unauthorized => asi_err_key,
        AssistantErrorKind.quota => asi_err_balance(service),
        AssistantErrorKind.forbidden => asi_err_region(service),
        AssistantErrorKind.network => asi_err_offline,
        AssistantErrorKind.timeout => asi_err_slow,
        AssistantErrorKind.rateLimit ||
        AssistantErrorKind.overloaded ||
        AssistantErrorKind.server =>
          asi_err_busy(service),
        AssistantErrorKind.model => asi_err_model(service),
        AssistantErrorKind.badRequest ||
        AssistantErrorKind.invalidResponse ||
        AssistantErrorKind.interrupted =>
          asi_err_unclear,
        AssistantErrorKind.cancelled => asi_cancelled,
      };

  String assistantKeyCheck(KeyCheck check, String service, String end) =>
      switch (check) {
        KeyCheck.saved => asi_key_saved(end),
        KeyCheck.noBalance => asi_key_saved_no_balance(service),
        KeyCheck.invalid => asi_err_key,
        KeyCheck.unreachable => asi_err_offline,
        KeyCheck.failed => asi_err_check_failed,
        KeyCheck.noModel => asi_err_model(service),
      };

  String assistantDone(AssistantDone d) {
    final s = d.subject ?? '';
    String onOff(String? v) => switch (v) {
          'true' => asi_on,
          'false' => asi_off,
          _ => v ?? '',
        };
    return switch (d.kind) {
      AssistantDoneKind.opened => asi_done_opened(s),
      AssistantDoneKind.playing => asi_done_playing(s),
      AssistantDoneKind.trailer => asi_done_trailer(s),
      AssistantDoneKind.favoriteAdded => asi_done_fav_added(s),
      AssistantDoneKind.favoriteRemoved => asi_done_fav_removed(s),
      AssistantDoneKind.markedWatched => asi_done_watched(s),
      AssistantDoneKind.markedUnwatched => asi_done_unwatched(s),
      AssistantDoneKind.settingChanged =>
        asi_done_setting(s, onOff(d.before), onOff(d.value)),
      AssistantDoneKind.navigated => asi_done_navigated,
      AssistantDoneKind.historyCleared =>
        asi_done_history_cleared(int.tryParse(d.value ?? '') ?? 0),
      AssistantDoneKind.historyRemoved => asi_done_history_removed(s),
      AssistantDoneKind.favoritesCleared =>
        asi_done_favs_cleared(int.tryParse(d.value ?? '') ?? 0),
      AssistantDoneKind.searchesCleared => asi_done_searches_cleared,
      AssistantDoneKind.accountDisconnected => asi_done_disconnected(s),
      AssistantDoneKind.declined => asi_done_declined,
      AssistantDoneKind.blocked => asi_done_blocked(s),
      AssistantDoneKind.connectionsFull => asi_done_connections,
      AssistantDoneKind.sourceSwitched => asi_done_source,
    };
  }

  /// Pregunta y «sí» de un cambio suelto sobre [subject].
  (String question, String yes) assistantChange(
          AssistantChange change, String raw) {
    // Puede ser texto del proveedor: corto, en una línea y sin comillas.
    final subject = AssistantToolbox.label(raw);
    return switch (change) {
        AssistantChange.addFavorite =>
          (asi_confirm_fav_add(subject), asi_confirm_yes),
        AssistantChange.removeFavorite =>
          (asi_confirm_fav_remove(subject), asi_confirm_yes),
        AssistantChange.markWatched =>
          (asi_confirm_watched(subject), asi_confirm_yes),
        AssistantChange.markUnwatched =>
          (asi_confirm_unwatched(subject), asi_confirm_yes),
        AssistantChange.changeSetting =>
          (asi_confirm_setting(subject), asi_confirm_parental_yes),
        AssistantChange.switchSource =>
          (asi_confirm_source(subject), asi_confirm_parental_yes),
      };
  }

  /// Pregunta y botón de «sí» de una confirmación, compuestos desde la acción
  /// real: el verbo, el objeto y la cantidad.
  (String question, String yes) assistantConfirm(AssistantConfirm what,
      {String? subject, int? count}) {
    final n = count ?? 0;
    return switch (what) {
      AssistantConfirm.clearHistoryPart when subject != null && n <= 1 => (
          asi_confirm_history_one(AssistantToolbox.label(subject)),
          asi_confirm_delete_yes(1)
        ),
      // Borrar en bloque alcanza también a lo que el asistente no enseña.
      AssistantConfirm.clearHistory ||
      AssistantConfirm.clearHistoryPart =>
        ('${asi_confirm_history(n)} $asi_confirm_history_all',
          asi_confirm_delete_yes(n)),
      AssistantConfirm.clearFavorites =>
        (asi_confirm_favorites(n), asi_confirm_delete_yes(n)),
      AssistantConfirm.clearSearches =>
        (asi_confirm_searches(n), asi_confirm_delete_yes(n)),
      AssistantConfirm.disconnectTrakt => (
          asi_confirm_disconnect('Trakt'),
          asi_confirm_disconnect_yes
        ),
      AssistantConfirm.disconnectDrive => (
          asi_confirm_disconnect('Google Drive'),
          asi_confirm_disconnect_yes
        ),
      AssistantConfirm.parentalSetting => (
          asi_confirm_parental(AssistantToolbox.label(subject ?? '')),
          asi_confirm_parental_yes
        ),
    };
  }
}
