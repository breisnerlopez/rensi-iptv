import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/screens/epg/epg_guide_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/epg/epg_channels.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/utils/navigate_by_content_type.dart';
import 'package:rensi_iptv/widgets/player/controls/player_controls_delegate.dart';
import 'package:rensi_iptv/widgets/player/controls/player_key_map.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_panels.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_player_controller.dart';

/// Enlaza el mapa de teclas del mando con los controles de TV del reproductor:
/// sus acciones abren la capa nueva y, con ella abierta, cruceta, OK y ATRÁS
/// son suyos aunque el usuario los haya cambiado.
///
/// [attach] devuelve la función que lo deshace.
abstract final class PlayerRemoteActions {
  static VoidCallback attach(TvPlayerController c) {
    RemoteActionHandler run(PlayerAction action) => (_) {
          c.run(action);
          return true;
        };
    RemoteActionHandler live(VoidCallback f) => (_) {
          if (!c.snap.isLive) return false;
          f();
          return true;
        };
    final undo = [
      for (final e in <RensiAction, RemoteActionHandler>{
        RensiAction.showTransport: run(PlayerAction.showTransport),
        RensiAction.showOptions: run(PlayerAction.showOptions),
        RensiAction.audioPicker: run(PlayerAction.audioPicker),
        RensiAction.subtitlePicker: run(PlayerAction.subtitlePicker),
        RensiAction.toggleSubtitles: run(PlayerAction.toggleSubtitles),
        RensiAction.toggleMyList: run(PlayerAction.toggleFavorite),
        RensiAction.streamInfo: run(PlayerAction.streamInfo),
        // El panel de información ya enseña fps, búfer y fotogramas perdidos.
        RensiAction.statistics: run(PlayerAction.streamInfo),
        // El retardo se ajusta en el selector de audio.
        RensiAction.audioDelay: run(PlayerAction.audioPicker),
        // Si no queda otro modo por probar, el reproductor lo dice.
        RensiAction.videoLooksWrong: (_) {
          c.tryVideoMode();
          return true;
        },
        RensiAction.episodeList: (_) {
          if (!c.snap.isEpisode) return false;
          c.run(PlayerAction.episodeList);
          return true;
        },
        RensiAction.showBanner: live(() => c.run(PlayerAction.showTransport)),
        RensiAction.channelList: live(() => c.run(PlayerAction.channelList)),
        RensiAction.lastChannel: live(() => c.run(PlayerAction.lastChannel)),
        RensiAction.enterChannelNumber:
            live(() => c.openPanel(TvPanelKind.keypad)),
        RensiAction.guideOverlay: (info) => _openGuide(c, info),
        // Los grupos viven en la sección En vivo.
        RensiAction.channelGroups: (_) {
          if (!c.snap.isLive || !c.delegate.canGoTo) return false;
          c.delegate.goTo(PlayerDestination.live);
          return true;
        },
        RensiAction.goToLiveEdge: live(() {
          c.delegate.goLive();
          c.reveal();
        }),
      }.entries)
        // Con la guía o un diálogo suyo delante, el mando no es del reproductor.
        RemoteActions.register(
            e.key, (info) => info.context.isPlayer && e.value(info)),
    ];
    bool open() => switch (c.layer) {
          // El banner sale con cada cambio de canal y no tiene nada que recorrer.
          TvPlayerLayer.none || TvPlayerLayer.banner =>
            c.prompt != TvPlayerPrompt.none ||
                c.numberEntry.isNotEmpty ||
                c.isSeeking,
          _ => true,
        };
    RemoteContextInfo.playerControlsOpen = open;
    return () {
      for (final u in undo) {
        u();
      }
      if (RemoteContextInfo.playerControlsOpen == open) {
        RemoteContextInfo.playerControlsOpen = null;
      }
    };
  }

  /// La guía encima del canal, que sigue sonando. Elegir otro canal cambia el de
  /// debajo; nunca hay dos vídeos abiertos (muchas cuentas solo admiten uno).
  static bool _openGuide(TvPlayerController c, RemoteContextInfo info) {
    final player = info.playerRoute;
    final navigator = player?.navigator;
    if (!c.snap.isLive ||
        player == null ||
        navigator == null ||
        AppState.currentPlaylist == null) {
      return false;
    }
    Future<void> closePlayer() async {
      if (!player.isActive) return;
      navigator.removeRoute(player);
      // Se desmonta (y suelta la conexión) en el fotograma siguiente.
      await WidgetsBinding.instance.endOfFrame;
    }

    Future<void> tune(BuildContext guide, ContentItem item) async {
      final key = EpgChannels.keyOf(item);
      final index = PlayerState.queue
              ?.indexWhere((q) => EpgChannels.keyOf(q) == key) ??
          -1;
      if (index >= 0 && player.isActive) {
        Navigator.of(guide).pop();
        c.goToChannel(index);
        return;
      }
      await closePlayer();
      if (guide.mounted) await navigateByContentType(guide, item);
    }

    final now = PlayerState.currentContent;
    unawaited(navigator.push(MaterialPageRoute<void>(
      settings: const RouteSettings(name: 'epg'),
      builder: (_) => EpgGuideScreen(
        channelId: now?.m3uItem?.id ?? now?.id,
        tune: tune,
        beforeArchive: closePlayer,
      ),
    )));
    return true;
  }
}
