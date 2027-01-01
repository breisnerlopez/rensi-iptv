import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/guia_icons.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/favorites_repository.dart';
import 'package:rensi_iptv/screens/epg/epg_format.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/epg/epg_channels.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/services/live/live_archive.dart';
import 'package:rensi_iptv/services/live/live_rules.dart';
import 'package:rensi_iptv/services/reminder_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/utils/navigate_by_content_type.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

/// Reproduce [item]; por defecto, abre el reproductor de directo encima.
typedef EpgTune = FutureOr<void> Function(
    BuildContext context, ContentItem item);

/// Sintoniza [channel]. Devuelve cuando se cierra el reproductor.
Future<void> epgTune(
    BuildContext context, Playlist playlist, EpgChannelRef channel,
    {EpgTune? tune}) async {
  final item = await EpgChannels(getIt<AppDatabase>())
      .resolve(playlist.id, playlist.type, channel.id);
  if (!context.mounted) return;
  if (item == null) {
    RensiToast.show(context, context.loc.epg_channel_gone, isError: true);
    return;
  }
  await (tune ?? navigateByContentType)(context, item);
}

/// ¿Está [start]–[end] en el archivo del proveedor? Solo lo ya empezado.
bool epgInArchive(int start, int archiveDays, int now) =>
    archiveDays > 0 &&
    start < now &&
    start > now - archiveDays.clamp(1, 14) * 86400;

/// Reproduce del archivo un programa ya empezado. Pasa por el control parental.
Future<void> epgPlayArchive(
  BuildContext context, {
  required String streamId,
  required EpgProgramme programme,
  String? categoryId,

  /// Por defecto, la activa. [streamId] es el id del canal en ella (en M3U, el
  /// de su fila).
  Playlist? playlist,

  /// Clave del canal, para su candado si lo tiene.
  String? channelKey,
}) async {
  if (!await parentalAllowsCategory(context, categoryId)) return;
  playlist ??= AppState.currentPlaylist;
  if (playlist != null &&
      channelKey != null &&
      await LiveRules.asksPinForKey(playlist.id, channelKey)) {
    if (!context.mounted || !await showParentalPinDialog(context)) return;
  }
  final url = playlist == null
      ? null
      : await LiveArchive.url(playlist, streamId,
          start: programme.startTime, minutes: programme.minutes);
  if (!context.mounted) return;
  if (url == null) {
    RensiToast.show(context, context.loc.epg_catchup_unavailable,
        isError: true);
    return;
  }
  // Se reproduce como un vídeo con salto, pero no queda en «Continuar viendo»:
  // la dirección caduca con el archivo.
  final item = ContentItem(
    streamId,
    programme.title,
    '',
    ContentType.vod,
    duration: Duration(minutes: programme.minutes),
    overrideUrl: url,
    isCatchup: true,
  );
  final black = RensiColors.dark(amoled: true).bg;
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => Scaffold(
        backgroundColor: black,
        body: SafeArea(
          child: SizedBox.expand(child: PlayerWidget(contentItem: item)),
        ),
      ),
    ),
  );
}

/// Pone o quita el recordatorio y lo dice. Devuelve cómo queda, o null si no se
/// pudo.
Future<bool?> epgToggleReminder(
  BuildContext context, {
  required String playlistId,
  required String channelKey,
  required String channelName,
  required EpgProgramme programme,
}) async {
  final service = ReminderService(getIt<AppDatabase>());
  final loc = context.loc;
  final start = programme.startTime;
  final was = await service.isSet(playlistId, channelKey, start);
  final on = await service.toggle(
    playlistId: playlistId,
    channelId: channelKey,
    title: programme.title,
    start: start,
    channelName: channelName,
  );
  if (!context.mounted) return on;
  if (!was && !on) {
    RensiToast.show(context, loc.reminder_needs_notifications, isError: true);
    return null;
  }
  RensiToast.show(context, on ? loc.epg_reminder_on : loc.epg_reminder_off,
      icon: on ? GuiaIcons.reminderOn : GuiaIcons.reminder);
  return on;
}

Future<bool?> epgToggleFavorite(
    BuildContext context, Playlist playlist, EpgChannelRef channel) async {
  final item = await EpgChannels(getIt<AppDatabase>())
      .resolve(playlist.id, playlist.type, channel.id);
  if (item == null) return null;
  final on = await FavoritesRepository().toggleFavorite(item);
  if (context.mounted) {
    RensiToast.show(
        context, on ? context.loc.epg_favorite_on : context.loc.epg_favorite_off,
        icon: on ? RensiIcons.favoriteOn : RensiIcons.favorite);
  }
  return on;
}

enum EpgSheetAction { watch, archive, reminder, assign }

/// Ficha de un programa (o de un hueco sin información), con lo que se puede
/// hacer con él.
Future<EpgSheetAction?> showEpgProgramme(
  BuildContext context, {
  required EpgChannelRef channel,
  required EpgProgramme programme,
  required int now,
  required bool hasReminder,
}) {
  final loc = context.loc;
  final future = programme.start > now;
  final live = programme.isLiveAt(now);
  final archive = epgInArchive(programme.start, channel.archiveDays, now);
  final day = epgDay(context, programme.startTime,
      DateTime.fromMillisecondsSinceEpoch(now * 1000));
  return remoteNavigable(context, () => showRensiDialog<EpgSheetAction>(
    context,
    title: programme.title,
    message: '${channel.name} · $day ${epgRange(programme.start, programme.end)}'
        '${programme.subtitle == null ? '' : '\n${programme.subtitle}'}',
    content: programme.description == null
        ? null
        : Builder(
            builder: (context) => Text(
              programme.description!,
              maxLines: RensiMetrics.of(context).isTv ? 9 : null,
              overflow: RensiMetrics.of(context).isTv
                  ? TextOverflow.ellipsis
                  : null,
              style: RensiType.of(context)
                  .body
                  .copyWith(color: RensiColors.of(context).text2),
            ),
          ),
    actions: [
      if (future)
        RensiDialogAction(
          label: hasReminder ? loc.epg_remove_reminder : loc.epg_remind,
          value: EpgSheetAction.reminder,
          style: hasReminder
              ? RensiButtonStyle.secondary
              : RensiButtonStyle.primary,
          autofocus: true,
        ),
      if (archive)
        RensiDialogAction(
          label: loc.epg_from_start,
          value: EpgSheetAction.archive,
          style: live ? RensiButtonStyle.secondary : RensiButtonStyle.primary,
          autofocus: !live,
        ),
      RensiDialogAction(
        label: loc.epg_watch_channel,
        value: EpgSheetAction.watch,
        style: live ? RensiButtonStyle.primary : RensiButtonStyle.secondary,
        autofocus: live || (!future && !archive),
      ),
    ],
  ));
}
