import 'package:flutter/material.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/redesign/rensi_widgets.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/utils/navigate_by_content_type.dart';

/// Qué catálogo muestra una [CatalogScreen].
enum CatalogKind { movies, series }

/// Catálogo de primer nivel («Películas» o «Series»).
///
/// Contrato para quien lo monta: es CONTENIDO de sección, sin `Scaffold` ni
/// barra propia, y ocupa el espacio que le den a la derecha del raíl. Con
/// IZQUIERDA en la primera columna del panel de categorías (y con ATRÁS en él)
/// no consume la tecla: la deja subir para que la sección vuelva al raíl.
class CatalogScreen extends StatefulWidget {
  const CatalogScreen({super.key, required this.kind});

  final CatalogKind kind;

  @override
  State<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends State<CatalogScreen> {
  late final Future<List<ContentItem>> _items = _load();

  Future<List<ContentItem>> _load() async {
    final playlist = AppState.currentPlaylist;
    if (playlist == null) return const [];
    final db = getIt<AppDatabase>();
    if (widget.kind == CatalogKind.movies) {
      final rows = await db.getTvHomeMovies(playlist.id, limit: 140);
      return [
        for (final m in rows)
          ContentItem(m.streamId, m.name, m.streamIcon, ContentType.vod,
              containerExtension: m.containerExtension, vodStream: m),
      ];
    }
    final rows = await db.getTvHomeSeries(playlist.id, limit: 140);
    return [
      for (final s in rows)
        ContentItem(s.seriesId, s.name, s.cover ?? '', ContentType.series,
            seriesStream: s),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<ContentItem>>(
      future: _items,
      builder: (context, snapshot) {
        final items = snapshot.data;
        if (items == null) {
          return const Center(child: CircularProgressIndicator());
        }
        return LayoutBuilder(
          builder: (context, box) => GridView.builder(
            padding: const EdgeInsets.fromLTRB(16, 24, 32, 24),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: box.maxWidth >= 840 ? 7 : (box.maxWidth >= 600 ? 5 : 3),
              childAspectRatio: 2 / 3,
              crossAxisSpacing: 13,
              mainAxisSpacing: 13,
            ),
            itemCount: items.length,
            itemBuilder: (context, i) => RensiPoster(
              item: items[i],
              width: double.infinity,
              autofocus: i == 0,
              onTap: () => navigateByContentType(context, items[i]),
            ),
          ),
        );
      },
    );
  }
}
