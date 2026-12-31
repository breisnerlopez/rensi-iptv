import 'package:flutter/material.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/screens/detail/series_detail_screen.dart';

/// Entrada pública a una serie desde Inicio, Buscar, catálogo, Mi lista y los
/// enlaces de Google TV. La ficha vive en `lib/screens/detail/`.
class SeriesScreen extends StatelessWidget {
  const SeriesScreen({super.key, required this.contentItem});

  final ContentItem contentItem;

  @override
  Widget build(BuildContext context) =>
      SeriesDetailScreen(contentItem: contentItem);
}
