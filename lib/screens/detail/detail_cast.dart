import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/cast_sender_controller.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/screens/detail/detail_player_page.dart';
import 'package:rensi_iptv/screens/detail/series_detail_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/cast/cast_protocol.dart';
import 'package:rensi_iptv/widgets/cast/cast_flow.dart';
import 'package:rensi_iptv/widgets/cast/cast_mini_controller.dart';

/// Enviar a la TV desde una ficha. Solo en teléfono y tableta: en la TV se ve.
bool canCastFrom(BuildContext context) =>
    !RensiFormFactor.of(context).isTv &&
    context.read<CastSenderController?>() != null;

/// Lo que la TV enseña en pausa, con lo que la ficha ya sabe.
CastMeta? castMetaOf({
  required String title,
  String? plot,
  int? year,
  int? tmdbId,
  String? posterPath,
  List<TmdbCredit> credits = const [],
}) {
  final meta = CastMeta(
    title: title,
    overview: plot ?? '',
    year: year,
    tmdbId: tmdbId,
    posterPath: posterPath,
    cast: [
      for (final c in credits.take(20))
        CastMetaMember(
          name: c.name,
          character: c.character ?? '',
          profilePath: c.profilePath,
        ),
    ],
  );
  return meta.isEmpty ? null : meta;
}

CastMedia movieCastMedia(ContentItem item, {String? title, CastMeta? meta}) =>
    CastMedia(
      channelId: item.id,
      contentType: 'vod',
      title: title ?? item.name,
      ext: item.containerExtension ?? '',
      imagePath: item.imagePath,
      playlistId: AppState.currentPlaylist?.id ?? '',
      historyId: DetailPlayerPage.historyKeyOf(item),
      url: item.m3uItem?.url ?? '',
      meta: meta,
    );

CastMedia episodeCastMedia(
  EpisodeView e, {
  required String title,
  required String series,
  required String? seriesId,
  CastMeta? meta,
}) => CastMedia(
  channelId: e.content.id,
  contentType: 'series',
  title: title,
  ext: e.content.containerExtension ?? '',
  imagePath: e.image ?? e.content.imagePath,
  playlistId: AppState.currentPlaylist?.id ?? '',
  seriesId: e.content.seriesId ?? seriesId,
  historyId: e.historyKey,
  season: e.season,
  episode: e.number,
  seriesTitle: series,
  durationMs: e.duration?.inMilliseconds ?? 0,
  url: e.content.m3uItem?.url ?? '',
  meta: meta,
);

/// Envía [queue] desde [index]. La primera vez guía hasta la TV y abre el mando;
/// con un envío en marcha lo sustituye.
Future<void> castFromDetail(
  BuildContext context,
  List<CastMedia> queue,
  int index,
) async {
  final controller = context.read<CastSenderController>();
  await startSeriesCastFlow(context, queue, index);
  if (context.mounted && controller.isCasting) {
    openCastControls(context, controller);
  }
}

/// Botón cuadrado junto al de reproducir.
class DetailCastButton extends StatelessWidget {
  const DetailCastButton({super.key, required this.onPressed});
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final casting =
        context.watch<CastSenderController?>()?.isCasting ?? false;
    final label = context.loc.cast_to_tv;
    return Tooltip(
      message: label,
      child: RensiFocusable(
        key: const ValueKey('f:ficha:enviar-tv'),
        fill: RensiColors.of(context).surface2,
        semanticLabel: label,
        onPressed: onPressed,
        child: SizedBox.square(
          dimension: RensiMetrics.of(context).buttonHeight,
          child: Icon(casting ? RensiIcons.castOn : RensiIcons.cast),
        ),
      ),
    );
  }
}
