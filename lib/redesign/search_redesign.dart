import 'package:flutter/material.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/screens/search/search_screen.dart';

/// Puerta de entrada a Buscar. La abren el raíl, el Inicio y las fichas; la
/// pantalla vive en `lib/screens/search/`.
class SearchRedesign extends StatelessWidget {
  const SearchRedesign({
    super.key,
    required this.onOpen,
    this.initialPerson,
    this.initialQuery,
    this.startWithVoice = false,
  });

  /// Abre lo elegido. Si devuelve un `Future` que termina al volver, la lista
  /// activa se restaura en ese momento (y si no, al cerrar la búsqueda).
  final void Function(ContentItem) onOpen;

  /// Abre directamente la filmografía de esta persona («tocar un actor»).
  final TmdbPerson? initialPerson;

  /// Empieza con esto escrito y, en TV, con el foco en el primer resultado.
  final String? initialQuery;

  /// Empieza escuchando (botón de búsqueda por voz del mando).
  final bool startWithVoice;

  @override
  Widget build(BuildContext context) => SearchScreen(
        onOpen: onOpen,
        initialPerson: initialPerson,
        initialQuery: initialQuery,
        startWithVoice: startWithVoice,
      );
}
