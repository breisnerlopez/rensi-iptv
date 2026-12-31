import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/drive/drive_link.dart';
import '../../../../models/playlist_model.dart';

class PlaylistUtils {
  /// Nombres propios: iguales en todos los idiomas.
  static String typeName(Playlist p) => DriveLink.isSource(p)
      ? 'Google Drive'
      : switch (p.type) {
          PlaylistType.xtream => 'Xtream Codes',
          PlaylistType.m3u => 'M3U',
        };

  static Color getPlaylistColor(PlaylistType type) {
    return switch (type) {
      PlaylistType.xtream => Colors.blue,
      PlaylistType.m3u => Colors.green,
    };
  }

  static IconData getPlaylistIcon(PlaylistType type) {
    return switch (type) {
      PlaylistType.xtream => Icons.stream,
      PlaylistType.m3u => Icons.playlist_play,
    };
  }

  /// «Hoy», «Ayer» o la fecha, en el idioma de la app y por días de calendario:
  /// lo añadido anoche es «Ayer» aunque no hayan pasado 24 horas.
  static String formatDate(BuildContext context, DateTime date,
      {DateTime? now}) {
    final today = now ?? DateTime.now();
    final local = date.toLocal();
    // En UTC: con el cambio de hora un día puede tener 23 horas.
    final days = DateTime.utc(today.year, today.month, today.day)
        .difference(DateTime.utc(local.year, local.month, local.day))
        .inDays;
    return switch (days) {
      0 => context.loc.epg_today,
      1 => context.loc.epg_yesterday,
      _ => DateFormat.yMMMd(Localizations.localeOf(context).toString())
          .format(local),
    };
  }
}
