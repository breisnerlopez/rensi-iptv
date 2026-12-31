// «Seguir viendo aquí»: detiene la TV y abre lo mismo en el teléfono, en el
// segundo exacto donde iba.
import 'package:rensi_iptv/design/design.dart';
import 'package:flutter/material.dart';

import '../../controllers/cast_sender_controller.dart';
import '../../models/content_type.dart';
import '../../models/m3u_item.dart';
import '../../models/playlist_content_model.dart';
import '../../services/app_navigator.dart';
import '../../services/app_state.dart';
import '../player_widget.dart';

Future<void> continueCastHere(
    BuildContext context, CastSenderController controller) async {
  final back = await controller.takeBack();
  final nav = appNavigatorKey.currentState ??
      (context.mounted ? Navigator.maybeOf(context, rootNavigator: true) : null);
  if (back == null || nav == null) return;
  final items = handbackItems(back);
  // El mando se cierra solo al dejar de enviar; esperar a que lo haga evita que
  // su cierre se lleve el reproductor recién abierto.
  await WidgetsBinding.instance.endOfFrame;
  await WidgetsBinding.instance.endOfFrame;
  if (!nav.mounted) return;
  await nav.push(MaterialPageRoute<void>(
    builder: (_) => Scaffold(
      backgroundColor: RensiColors.dark(amoled: true).bg,
      body: PlayerWidget(
        contentItem: items[back.index],
        queue: items,
        // Sin posición (falló al abrir) decide el historial del teléfono.
        startPositionMs: back.positionMs > 0 ? back.positionMs : null,
        skipCastGate: true,
      ),
    ),
  ));
}

/// Los elementos de la cola en la forma que abre el reproductor.
List<ContentItem> handbackItems(CastHandback back) => [
      for (final m in back.queue)
        ContentItem(
          m.historyId.isNotEmpty && m.localFilePath == null
              ? m.historyId
              : m.channelId,
          m.title,
          m.imagePath,
          switch (m.contentType) {
            'live' => ContentType.liveStream,
            'series' => ContentType.series,
            _ => m.isDownloadedSeries ? ContentType.series : ContentType.vod,
          },
          containerExtension: m.ext.isEmpty ? null : m.ext,
          season: m.season,
          seriesId: m.seriesId,
          overrideUrl: m.localFilePath ?? (m.url.isEmpty ? null : m.url),
          m3uItem: AppState.m3uItems
              ?.cast<M3uItem?>()
              .firstWhere((it) => it!.id == m.channelId, orElse: () => null),
        ),
    ];
