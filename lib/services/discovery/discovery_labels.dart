import 'package:rensi_iptv/l10n/app_localizations.dart';

import 'discovery_models.dart';

/// Textos de las tarjetas, en un solo sitio para TV, móvil y avisos.
abstract final class DiscoveryLabels {
  static String code(AppLocalizations l, EpisodeKey k) =>
      k.$1 == 0 ? l.dsc_special(k.$2) : l.dsc_episode_code(k.$1, k.$2);

  /// «Siguiente · T1 E4», «Nueva temporada · T2 E1», «Continuar · T1 E3»…
  static String upNext(AppLocalizations l, UpNextItem i) {
    final e = i.episode;
    if (e == null) {
      final last = i.last;
      return last == null ? l.dsc_open_unknown : l.dsc_open_after(code(l, last));
    }
    final c = code(l, e.key);
    return switch (i.kind) {
      UpNextAction.resume => l.dsc_continue(c),
      UpNextAction.rewatch => l.dsc_rewatch(c),
      UpNextAction.next || UpNextAction.open =>
        i.last != null && e.season > i.last!.$1 && i.last!.$1 > 0
            ? l.dsc_new_season(c)
            : l.dsc_next(c),
    };
  }

  static String newEpisodes(AppLocalizations l, NewEpisodesItem i) =>
      i.episodes.isEmpty
          ? l.dsc_updated
          : l.dsc_new_count(i.episodes.length, code(l, i.episodes.first));

  /// Segunda línea de la franja del Inicio: título propio del episodio, lo que
  /// queda después, versión y fuente.
  static List<String> details(
    AppLocalizations l,
    UpNextItem i, {
    bool source = false,
  }) =>
      [
        upNext(l, i),
        if (i.remaining > 0) l.dsc_episodes_left(i.remaining),
        if (i.version.label case final String v) v,
        if (source) i.version.playlist.name,
      ];
}
