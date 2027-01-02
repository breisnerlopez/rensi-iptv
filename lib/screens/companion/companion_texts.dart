// De los códigos que contesta la TV a lo que se le dice a la persona. Un solo
// sitio: la TV nunca manda frases.
import 'package:intl/intl.dart';
import '../../controllers/companion_controller.dart';
import '../../controllers/companion_models.dart';
import '../../l10n/app_localizations.dart';
import '../../services/cast/cast_handoff.dart';
import '../../services/commands/app_commands.dart';
import '../../services/commands/areas/companion_commands.dart';
import '../../widgets/player/controls/track_labels.dart'
    show channelsLabel, codecLabel, formatClock, languageName;

/// Por qué no se pudo hacer lo pedido. [forBack]: la orden era «Atrás».
///
/// [forKey]: la orden era una tecla o escribir (ahí `busy` es «la TV está
/// preguntando algo», no «otro está abriendo»).
String companionError(AppLocalizations loc, String? code,
        {bool forBack = false, bool forKey = false}) =>
    switch (code) {
      HandoffCode.busy when forKey || forBack => loc.mtv_err_tv_asking,
      CompanionCode.atRoot => loc.mtv_err_at_root,
      CompanionLocal.unreachable ||
      CompanionLocal.timeout =>
        loc.mtv_err_unreachable,
      CompanionCode.parental => loc.mtv_err_parental_detail,
      CommandError.locked => loc.mtv_err_locked,
      CompanionCode.notFound => loc.mtv_err_not_found,
      CompanionCode.noSource => loc.mtv_no_source,
      HandoffCode.otherSource => loc.mtv_err_other_source,
      HandoffCode.busy => loc.mtv_err_busy,
      CompanionCode.inPlayer =>
        forBack ? loc.mtv_err_back_in_player : loc.mtv_err_in_player,
      CompanionCode.nothing => loc.mtv_err_nothing,
      CompanionCode.live => loc.mtv_err_live,
      CompanionCode.last => loc.mtv_err_last,
      CompanionCode.noField => loc.mtv_err_no_field,
      CommandError.rate => loc.mtv_err_rate,
      CommandError.off => loc.mtv_err_off,
      CommandError.forbidden => loc.mtv_err_denied,
      CommandError.unknown ||
      HandoffCode.version ||
      HandoffCode.unsupported =>
        loc.mtv_err_outdated,
      _ => loc.mtv_err_failed,
    };

/// Cómo acabó «Pasar a la otra TV».
String companionMoveResult(AppLocalizations loc, String code, String device) =>
    switch (code) {
      HandoffCode.opened || CompanionLocal.moved => loc.mtv_moved(device),
      HandoffCode.busy => loc.mtv_err_busy,
      HandoffCode.parental => loc.mtv_move_parental(device),
      HandoffCode.noSource ||
      HandoffCode.otherSource ||
      HandoffCode.notFound =>
        loc.mtv_move_no_source(device),
      CompanionLocal.cannotMove => loc.mtv_move_cannot,
      CompanionLocal.noOtherTv => loc.mtv_move_none,
      CompanionLocal.unreachable ||
      CompanionLocal.timeout =>
        loc.mtv_move_unreachable(device),
      CompanionCode.nothing => loc.mtv_err_nothing,
      HandoffCode.off ||
      HandoffCode.unsupported ||
      HandoffCode.version =>
        loc.mtv_err_outdated,
      _ => loc.mtv_move_failed(device),
    };

String kindLabel(AppLocalizations loc, TvEntry e) => switch (e.kind) {
      CatalogEntry.live => loc.mtv_kind_channel,
      CatalogEntry.show => loc.mtv_kind_show,
      CatalogEntry.episode => loc.mtv_kind_episode,
      _ => loc.mtv_kind_movie,
    };

/// «T1 E3», «Episodio 3» o ''.
String episodeLabel(AppLocalizations loc, int? season, int? episode) {
  if (episode == null) {
    return season == null ? '' : loc.mtv_season_n('$season');
  }
  return season == null
      ? loc.mtv_episode_n('$episode')
      : loc.mtv_episode_code('$season', '$episode');
}

/// La línea de debajo del título: de qué serie es, qué episodio, qué tipo.
String entrySubtitle(AppLocalizations loc, TvEntry e) => [
      if (e.isEpisode && e.seriesTitle.isNotEmpty) e.seriesTitle,
      if (e.isEpisode) episodeLabel(loc, e.season, e.episode),
      if (!e.isEpisode) kindLabel(loc, e),
    ].where((s) => s.isNotEmpty).join(' · ');

String entryTitle(AppLocalizations loc, TvEntry e) {
  if (e.title.isNotEmpty) return e.title;
  final code = episodeLabel(loc, e.season, e.episode);
  if (code.isNotEmpty) return code;
  return e.seriesTitle.isNotEmpty ? e.seriesTitle : kindLabel(loc, e);
}

String clock(int ms) => formatClock(Duration(milliseconds: ms < 0 ? 0 : ms));

/// Nombre legible de una pista: su idioma con nombre («Español», no «spa»);
/// si no lo dice, su título; si tampoco, «Pista n».
String trackName(AppLocalizations loc, TvTrack t, int ordinal) {
  final language = languageName(t.language);
  final title = t.title.trim();
  final lower = title.toLowerCase();
  final forced = lower.contains('forced') ||
      lower.contains('forzad') ||
      lower.contains('forcé');
  if (language != null) {
    return forced ? loc.mtv_track_forced(language) : language;
  }
  return title.isNotEmpty ? title : loc.mtv_track_n('$ordinal');
}

/// Segunda línea de una pista: su título si aporta, canales y códec.
String trackDetail(AppLocalizations loc, TvTrack t, int ordinal) {
  final name = trackName(loc, t, ordinal).toLowerCase();
  final title = t.title.trim();
  return [
    if (title.isNotEmpty && !name.contains(title.toLowerCase())) title,
    channelsLabel(t.channels, loc),
    if (t.codec.isNotEmpty) codecLabel(t.codec),
  ].whereType<String>().join(' · ');
}

/// «1,5×» o «1.5×» según el idioma (como la página del navegador), siempre
/// con cifras occidentales.
String speedName(AppLocalizations loc, int hundredths) {
  if (hundredths == 100) return loc.mtv_speed_normal;
  final plain = (hundredths / 100)
      .toStringAsFixed(2)
      .replaceFirst(RegExp(r'0$'), '');
  String text;
  try {
    text = NumberFormat('0.##', loc.localeName).format(hundredths / 100);
    if (!RegExp(r'^[0-9.,]+$').hasMatch(text)) text = plain;
  } catch (_) {
    text = plain;
  }
  return '$text×';
}
