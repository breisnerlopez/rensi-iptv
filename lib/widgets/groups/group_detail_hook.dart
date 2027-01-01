import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/screens/detail/detail_services.dart';
import 'package:rensi_iptv/screens/detail/detail_widgets.dart';
import 'package:rensi_iptv/screens/groups_content/group_list_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/utils/get_playlist_type.dart';
import 'package:rensi_iptv/utils/provider_title.dart';
import 'package:rensi_iptv/widgets/groups/group_catalog.dart';
import 'package:rensi_iptv/widgets/groups/group_recommend.dart';
import 'package:rensi_iptv/widgets/groups/group_scope.dart';

/// El enganche de «Mi grupo» en las fichas de película y de serie: UNA entrada
/// en el menú «Más». Todo lo demás vive aquí para que la ficha solo tenga que
/// llamar a [groupMenuItems].

/// Si el título de esta ficha puede contarse al grupo. Falso sin grupo, con la
/// función apagada, o si es de una categoría oculta, bloqueada o de adultos
/// (aunque se haya dado el PIN): entonces la entrada ni aparece.
Future<bool> groupAllows(ContentItem item) async {
  if (item.contentType == ContentType.liveStream) return false;
  await GroupScope.ensure();
  if (GroupScope.active == null) return false;
  String? category;
  try {
    if (isM3u && item.contentType == ContentType.series) {
      category = await DetailServices.instance.m3uSeriesCategory(item.id);
    }
  } catch (_) {
    return false;
  }
  return GroupCatalog.canRecommend(item, AppState.currentPlaylist?.id,
      category: category);
}

/// «Recomendar al grupo» (o «Quitar del grupo» si ya está en la lista).
///
/// Viaja el título de TMDb si la ficha lo conoce ([tmdb]); si no,
/// [fallbackTitle] limpio de lo que le añade el proveedor (calidad, idioma,
/// etiquetas). Del póster, la RUTA en TMDb: nunca la carátula del proveedor.
List<DetailMenuItem> groupMenuItems(
  BuildContext context, {
  required bool allowed,
  required bool series,
  required int? tmdbId,
  required int? year,
  required String fallbackTitle,
  TmdbDetailResult? tmdb,
}) {
  final service = GroupScope.active;
  if (!allowed || service == null) return const [];
  // Lo de TMDb solo vale si es de ESTE título (puede ir un paso por detrás
  // tras «Corregir coincidencia»).
  final same = tmdb != null && tmdb.id == tmdbId ? tmdb : null;
  final known = (same?.title ?? '').trim();
  final pick = GroupPick(
    isShow: series,
    tmdb: tmdbId,
    title: known.isNotEmpty ? known : cleanProviderTitle(fallbackTitle),
    year: year,
    poster: same?.posterPath ?? '',
  );
  final listed = GroupRecommend.inList(service, pick);
  return [
    DetailMenuItem(
      id: 'grupo',
      icon: listed ? RensiIcons.close : RensiIcons.send,
      label: GroupRecommend.label(context, service, pick),
      onSelected: () => GroupRecommend.toggle(
        context,
        service,
        pick,
        onOpenList: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
              builder: (_) => GroupListScreen(service: service)),
        ),
      ),
    ),
  ];
}
