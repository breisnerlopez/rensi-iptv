// Piezas que comparten el mando, el minicontrol y la notificación de casting.
import 'package:rensi_iptv/design/design.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../controllers/cast_sender_controller.dart';
import '../../l10n/app_localizations.dart';
import '../../redesign/rensi_widgets.dart';
import '../../services/cast/cast_protocol_v2.dart';
import '../../utils/app_themes.dart';

/// H:MM:SS (o M:SS bajo una hora).
String castClock(int ms) {
  if (ms <= 0) return '0:00';
  final d = Duration(milliseconds: ms);
  final m = d.inMinutes % 60;
  final ss = (d.inSeconds % 60).toString().padLeft(2, '0');
  return d.inHours > 0
      ? '${d.inHours}:${m.toString().padLeft(2, '0')}:$ss'
      : '$m:$ss';
}

/// «T1 E3», o '' si no es un episodio numerado.
String castEpisodeCode(AppLocalizations loc, CastMedia? m) =>
    m?.season == null || m?.episode == null
        ? ''
        : loc.cst_episode_code(m!.season!, m.episode!);

/// «T1 E3 · Título».
String castTitleLine(AppLocalizations loc, CastMedia? m) {
  final code = castEpisodeCode(loc, m);
  final title = m?.title ?? '';
  if (code.isEmpty) return title;
  return title.isEmpty ? code : '$code · $title';
}

/// Una línea con la situación del envío.
String castStatusText(
    AppLocalizations loc, CastSenderController c, String device) {
  if (c.isReconnecting) return loc.cst_reconnecting;
  // «Sigue reproduciendo» solo si era así: en pausa no se afirma.
  if (c.connectionLost) {
    return c.isTvPlaying ? loc.cst_lost(device) : loc.cst_lost_body;
  }
  if (c.isAsking) return loc.cst_still_title;
  if (c.tvError != null) return loc.cst_error_title(device);
  return loc.cst_playing_here(device);
}

String castErrorText(AppLocalizations loc, String code) => switch (code) {
      CastErrorCode.forbidden => loc.cst_err_forbidden,
      CastErrorCode.notFound => loc.cst_err_not_found,
      CastErrorCode.unsupported => loc.cst_err_unsupported,
      CastErrorCode.network => loc.cst_err_network,
      CastErrorCode.timeout => loc.cst_err_timeout,
      CastErrorCode.tvClosed => loc.cst_err_tv_closed,
      _ => loc.cst_err_unknown,
    };

/// Imagen de lo que se envía, con un icono si no hay.
class CastArtwork extends StatelessWidget {
  const CastArtwork(
      {super.key,
      required this.media,
      required this.width,
      required this.height,
      this.radius = 8});
  final CastMedia? media;
  final double width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final r = rensi(context);
    final live = media?.contentType == 'live';
    final fallback = Center(
        child: Icon(live ? RensiIcons.liveOn : RensiIcons.movies,
            color: r.text3, size: width * 0.4));
    final url = (media?.imagePath ?? '').isNotEmpty
        ? media!.imagePath
        : (media?.meta?.posterUrl ?? '');
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Container(
          width: width,
          height: height,
          color: r.surface3,
          child: url.startsWith('http')
              ? CachedNetworkImage(
                  imageUrl: url,
                  // El logotipo de un canal no se recorta.
                  fit: live ? BoxFit.contain : BoxFit.cover,
                  memCacheHeight:
                      (height * MediaQuery.devicePixelRatioOf(context)).round(),
                  placeholder: (_, __) => fallback,
                  errorWidget: (_, __, ___) => fallback,
                )
              : fallback,
        ),
      ),
    );
  }
}

/// Texto secundario de una pista: «Español · AC3 · 5.1».
String castTrackDetail(AppLocalizations loc, CastTrack t) => [
      if (t.codec.isNotEmpty) t.codec.toUpperCase(),
      if (t.channels == 6)
        '5.1'
      else if (t.channels == 8)
        '7.1'
      else if (t.channels > 0)
        '${t.channels}.0',
      if (t.forced) loc.cst_track_forced,
    ].join(' · ');

TextStyle castLabelStyle(BuildContext context) =>
    TextStyle(color: rensi(context).text2, fontSize: AppThemes.labelSize);
