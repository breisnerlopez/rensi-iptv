import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/epg_entry.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/services/service_locator.dart';

/// De dónde sale la programación guardada en el dispositivo.
abstract interface class GuideStore {
  /// Programas de [item] entre [from] y [to], en orden. Vacío = no se sabe.
  Future<List<EpgEntry>> range(ContentItem item, DateTime from, DateTime to);
}

typedef GuideOpener = Future<void> Function(BuildContext context,
    {ContentItem? channel, void Function(ContentItem channel)? onTune});

/// ÚNICO punto en el que la navegación toca la guía.
///
/// AL FUSIONAR `feat/guia-epg`: sustituir este archivo por
/// `estado/agentes/nav-guide_bridge.dart.txt`. Con [open] distinto de null
/// aparecen la tecla GUÍA y el botón «Guía» de TV en vivo.
abstract final class GuideBridge {
  static GuideStore Function(String playlistId) store = DatabaseGuideStore.new;

  /// La guía en rejilla, o null mientras la app no la tenga.
  static GuideOpener? open;
}

/// La guía XMLTV de la base de datos principal.
class DatabaseGuideStore implements GuideStore {
  DatabaseGuideStore(this.playlistId, {AppDatabase? database})
      : _db = database ?? getIt<AppDatabase>();

  final String playlistId;
  final AppDatabase _db;

  @override
  Future<List<EpgEntry>> range(
      ContentItem item, DateTime from, DateTime to) async {
    final channel = guideIdOf(item);
    if (channel == null) return const [];
    return [
      for (final p in await _db.getEpgForChannel(channel, playlistId,
          from: from, to: to))
        EpgEntry(
          id: '${p.channelId}-${p.start.millisecondsSinceEpoch}',
          channelId: p.channelId,
          title: p.title,
          description: p.description ?? '',
          start: p.start,
          end: p.stop,
        ),
    ];
  }
}

/// `epg_channel_id` del panel o `tvg-id` del M3U; null si el canal no lo trae.
String? guideIdOf(ContentItem item) {
  final id = item.liveStream?.epgChannelId ?? item.m3uItem?.tvgId;
  return id == null || id.isEmpty ? null : id;
}
