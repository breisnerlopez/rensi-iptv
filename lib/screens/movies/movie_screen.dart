import 'package:flutter/material.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/screens/detail/detail_player_page.dart';
import 'package:rensi_iptv/screens/detail/movie_detail_screen.dart';

/// Entrada pública a una película desde Inicio, Buscar, catálogo, Mi lista y
/// los enlaces de Google TV. La ficha vive en `lib/screens/detail/`.
class MovieScreen extends StatelessWidget {
  const MovieScreen(
      {super.key, required this.contentItem, this.autoPlay = false});

  final ContentItem contentItem;

  /// Reproducir sin pasar por la ficha («Seguir viendo», portada). La ruta ES
  /// el reproductor: ATRÁS vuelve a donde se pulsó y quien la abrió recupera
  /// el control al cerrarse el vídeo, con el historial ya cambiado.
  final bool autoPlay;

  @override
  Widget build(BuildContext context) => autoPlay
      ? DetailPlayerPage(
          item: contentItem,
          queue: [contentItem],
          whenGone: (_) =>
              MovieDetailScreen(contentItem: contentItem, gone: true),
        )
      : MovieDetailScreen(contentItem: contentItem);
}
