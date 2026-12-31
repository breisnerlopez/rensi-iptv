import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/components/artwork.dart';
import 'package:rensi_iptv/design/components/badge.dart';
import 'package:rensi_iptv/design/components/progress.dart';
import 'package:rensi_iptv/design/rensi_focus.dart';
import 'package:rensi_iptv/design/rensi_icons.dart';
import 'package:rensi_iptv/design/rensi_tokens.dart';
import 'package:rensi_iptv/design/rensi_typography.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';

/// Alto que ocupa una línea de [style] con el tamaño de texto del usuario.
double _line(BuildContext context, TextStyle style) =>
    (MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height!)
        .ceilToDouble();

const double _labelGap = 6;

/// «visto al 40 %», para lectores de pantalla.
String _progressLabel(AppLocalizations? l10n, double progress) {
  final percent = (progress.clamp(0.0, 1.0) * 100).round();
  return l10n?.acc_progress(percent) ?? '$percent %';
}

/// Póster 2:3 con rótulo debajo. El anillo va SOLO alrededor de la imagen.
///
/// En una rejilla o carril reserva [sizeOf]; el widget mide 10 dp más que la
/// imagen en TV (reserva del anillo).
class RensiPosterCard extends StatelessWidget {
  const RensiPosterCard({
    super.key,
    required this.title,
    required this.onPressed,
    this.imageUrl,
    this.imageProvider,
    this.onLongPress,
    this.onFocusChange,
    this.width,
    this.rating,
    this.badge,
    this.isNew = false,
    this.watched = false,
    this.favorite = false,
    this.progress,
    this.showTitle = true,
    this.logo = false,
    this.autofocus = false,
    this.focusNode,
    this.reveal = const RensiReveal.minimal(),
  });

  final String title;
  final String? imageUrl;
  final ImageProvider? imageProvider;
  final VoidCallback? onPressed;

  /// OK largo, MENU o toque largo.
  final VoidCallback? onLongPress;
  final ValueChanged<bool>? onFocusChange;

  /// Ancho de la imagen; por defecto, el de carril de esta superficie.
  final double? width;

  /// Nota ya formateada («7,4»).
  final String? rating;

  /// Insignia neutra arriba (p. ej. «4K»). [isNew] tiene prioridad.
  final String? badge;
  final bool isNew, watched, favorite;

  /// Avance de 0 a 1.
  final double? progress;
  final bool showTitle, autofocus;

  /// La imagen es un logo de canal: entero y con aire, sin recortar.
  final bool logo;
  final FocusNode? focusNode;
  final RensiReveal reveal;

  /// Tamaño total (imagen + anillo + rótulo) para un ancho de imagen.
  static Size sizeOf(BuildContext context,
      {double? width, bool showTitle = true}) {
    final w = width ?? RensiMetrics.of(context).posterWidth;
    final r = 2 * RensiFocusSpec.reserveOf(context);
    final label = showTitle
        ? _labelGap + _line(context, _titleStyle(context)) - r / 2
        : 0.0;
    return Size(w + r, w * 1.5 + r + label);
  }

  static TextStyle _titleStyle(BuildContext context) {
    final t = RensiType.of(context);
    return RensiFormFactor.of(context).isTv ? t.label : t.caption;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final w = width ?? RensiMetrics.of(context).posterWidth;
    return RensiFocusable(
      kind: RensiFocusKind.ring,
      focusNode: focusNode,
      autofocus: autofocus,
      onPressed: onPressed,
      onLongPress: onLongPress,
      onFocusChange: onFocusChange,
      reveal: reveal,
      semanticLabel: [
        title,
        if (isNew) l10n?.dis_new else badge,
        if (rating != null) l10n?.acc_rating(rating!) ?? rating,
        if (watched) l10n?.dis_watched,
        if (favorite) l10n?.dis_in_my_list,
        if (progress != null && !watched)
          _progressLabel(l10n, progress!),
      ].whereType<String>().join(', '),
      footer: showTitle
          ? _Footer(
              width: w,
              child: Builder(builder: (context) {
                final tone = RensiTone.of(context);
                final style = _titleStyle(context);
                return Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: (tone.focused ? style.weight(700) : style).copyWith(
                      color: tone.focused ? tone.primary : tone.secondary),
                );
              }),
            )
          : null,
      child: SizedBox(
        width: w,
        height: w * 1.5,
        child: _Overlays(
          rating: rating,
          badge: badge,
          isNew: isNew,
          watched: watched,
          favorite: favorite,
          progress: progress,
          child: RensiArtwork(
            url: imageUrl,
            imageProvider: imageProvider,
            title: title,
            logo: logo,
            logoInset: logo ? RensiSpace.s3 : 0,
            titleInset: rating != null ? 26 : (progress != null ? 8 : 0),
          ),
        ),
      ),
    );
  }
}

/// Tarjeta 16:9 («Continuar viendo», episodios sueltos, canales). Debajo,
/// título y una línea de datos («T1 E3 · quedan 34 min»).
class RensiLandscapeCard extends StatelessWidget {
  const RensiLandscapeCard({
    super.key,
    required this.title,
    required this.onPressed,
    this.subtitle,
    this.imageUrl,
    this.imageProvider,
    this.onLongPress,
    this.onFocusChange,
    this.width,
    this.badge,
    this.isLive = false,
    this.isNew = false,
    this.watched = false,
    this.favorite = false,
    this.progress,
    this.logo = false,
    this.autofocus = false,
    this.focusNode,
    this.reveal = const RensiReveal.minimal(),
  });

  final String title;
  final String? subtitle, imageUrl, badge;
  final ImageProvider? imageProvider;
  final VoidCallback? onPressed, onLongPress;
  final ValueChanged<bool>? onFocusChange;
  final double? width, progress;
  final bool isLive, isNew, watched, favorite, autofocus;

  /// La imagen es un logo de canal: se muestra entera, sin recortar.
  final bool logo;
  final FocusNode? focusNode;
  final RensiReveal reveal;

  static Size sizeOf(BuildContext context, {double? width}) {
    final m = RensiMetrics.of(context);
    final w = width ?? m.landscapeWidth;
    final r = 2 * RensiFocusSpec.reserveOf(context);
    final t = RensiType.of(context);
    return Size(
      w + r,
      w * 9 / 16 +
          r / 2 +
          _labelGap +
          _line(context, t.label) +
          _line(context, t.caption),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final w = width ?? RensiMetrics.of(context).landscapeWidth;
    return RensiFocusable(
      kind: RensiFocusKind.ring,
      focusNode: focusNode,
      autofocus: autofocus,
      onPressed: onPressed,
      onLongPress: onLongPress,
      onFocusChange: onFocusChange,
      reveal: reveal,
      semanticLabel: [
        title,
        subtitle,
        if (isLive) l10n?.dis_live,
        if (isNew) l10n?.dis_new,
        if (!isLive && !isNew) badge,
        if (watched) l10n?.dis_watched,
        if (favorite) l10n?.dis_in_my_list,
        if (progress != null && !watched)
          _progressLabel(l10n, progress!),
      ].whereType<String>().join(', '),
      footer: _Footer(
        width: w,
        child: Builder(builder: (context) {
          final tone = RensiTone.of(context);
          final t = RensiType.of(context);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.label.weight(700).copyWith(color: tone.primary)),
              Text(subtitle ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.caption.copyWith(color: tone.secondary)),
            ],
          );
        }),
      ),
      child: SizedBox(
        width: w,
        height: w * 9 / 16,
        child: _Overlays(
          badge: badge,
          isLive: isLive,
          isNew: isNew,
          watched: watched,
          favorite: favorite,
          progress: progress,
          child: RensiArtwork(
            url: imageUrl,
            imageProvider: imageProvider,
            title: title,
            logo: logo,
            framed: true,
            titleInset: progress != null ? 8 : 0,
          ),
        ),
      ),
    );
  }
}

/// Rótulo bajo la imagen, alineado con ella y sin cambiar de sitio al enfocar.
class _Footer extends StatelessWidget {
  const _Footer({required this.width, required this.child});
  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reserve = RensiFocusSpec.reserveOf(context);
    return Padding(
      padding: EdgeInsetsDirectional.only(
          start: reserve, end: reserve, top: _labelGap - reserve),
      child: SizedBox(width: width, child: ExcludeSemantics(child: child)),
    );
  }
}

/// Lo que se superpone a una carátula: insignias, visto, favorito y progreso.
class _Overlays extends StatelessWidget {
  const _Overlays({
    required this.child,
    this.rating,
    this.badge,
    this.isNew = false,
    this.isLive = false,
    this.watched = false,
    this.favorite = false,
    this.progress,
  });

  final Widget child;
  final String? rating, badge;
  final bool isNew, isLive, watched, favorite;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final p = watched ? null : progress;
    final bottom = 6.0 + (p != null ? 6 : 0);
    return ExcludeSemantics(
      child: Stack(
        fit: StackFit.expand,
        children: [
          child,
          if (isLive || isNew || badge != null)
            PositionedDirectional(
              top: 6,
              start: 6,
              child: isLive
                  ? RensiBadge.live(l10n?.dis_live ?? '')
                  : isNew
                      ? RensiBadge.accent(l10n?.dis_new ?? '')
                      : RensiBadge(badge!),
            ),
          if (favorite)
            const PositionedDirectional(
              top: 6,
              end: 6,
              child: _Mark(icon: RensiIcons.myListOn),
            ),
          if (rating != null)
            PositionedDirectional(
              bottom: bottom,
              start: 6,
              child: RensiBadge.rating(rating!),
            ),
          if (watched)
            const PositionedDirectional(
              bottom: 6,
              end: 6,
              child: _Mark(icon: RensiIcons.check, done: true),
            ),
          if (p != null)
            Positioned(
              left: 6,
              right: 6,
              bottom: 5,
              child: RensiProgressBar(value: p, onImage: true),
            ),
        ],
      ),
    );
  }
}

class _Mark extends StatelessWidget {
  const _Mark({required this.icon, this.done = false});
  final IconData icon;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final d = RensiColors.dark();
    return Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        shape: done ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: done ? null : RensiRadius.badgeAll,
        color: done ? d.ok : d.overVideo,
      ),
      child: Icon(icon, size: 13, color: done ? d.bg : d.text),
    );
  }
}
