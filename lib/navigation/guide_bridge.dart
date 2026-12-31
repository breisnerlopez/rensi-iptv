import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/models/epg_entry.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/screens/epg/epg_guide_screen.dart';
import 'package:rensi_iptv/services/epg/epg_channels.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/services/epg/epg_repository.dart';

/// De dónde sale la programación guardada en el dispositivo.
abstract interface class GuideStore {
  /// Avisa cuando hay guía nueva; null si no cambia nunca.
  Listenable? get changes;

  /// Programas de [item] entre [from] y [to], en orden. Vacío = no se sabe.
  Future<List<EpgEntry>> range(ContentItem item, DateTime from, DateTime to);
}

typedef GuideOpener = Future<void> Function(BuildContext context,
    {ContentItem? channel});

/// ÚNICO punto en el que la navegación toca la guía. Los tests lo sustituyen.
abstract final class GuideBridge {
  static GuideStore Function(String playlistId) store = EpgGuideStore.new;

  /// La guía en rejilla (tecla GUÍA y botón «Guía» de TV en vivo).
  static GuideOpener open = openGuideGrid;

  static Future<void> openGuideGrid(BuildContext context,
          {ContentItem? channel}) =>
      openEpgGuide(context, channelId: channel?.m3uItem?.id ?? channel?.id);
}

/// La guía de la app, en su propia base de datos (`epg.db`).
class EpgGuideStore implements GuideStore {
  EpgGuideStore(this.playlistId, {EpgStore? store})
      : _store = store ?? EpgRepository.instance;

  final String playlistId;
  final EpgStore _store;

  @override
  Listenable get changes => _store.changes;

  @override
  Future<List<EpgEntry>> range(
      ContentItem item, DateTime from, DateTime to) async {
    final key = EpgChannels.keyOf(item);
    final rows = (await _store.range(playlistId, [key], from, to))[key] ??
        const <EpgProgramme>[];
    return [
      for (final (i, row) in rows.indexed)
        // La sinopsis se lee aparte, y la ficha solo enseña la del primero.
        _entry(key, i == 0 ? await _store.details(row) : row),
    ];
  }

  static EpgEntry _entry(String key, EpgProgramme p) => EpgEntry(
        id: '$key-${p.start}',
        channelId: key,
        title: p.title,
        description: p.description ?? '',
        start: p.startTime,
        end: p.endTime,
      );
}
