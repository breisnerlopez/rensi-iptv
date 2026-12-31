import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/rensi_icons.dart';
import 'package:rensi_iptv/design/rensi_tokens.dart';
import 'package:rensi_iptv/design/rensi_typography.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';

enum _BadgeKind { neutral, accent, live, rating }

/// Insignia de 18 dp (16 en móvil): FHD, NUEVO, EN VIVO, nota. Trae su propio
/// fondo, así que se lee sobre cualquier carátula.
class RensiBadge extends StatelessWidget {
  /// Dato técnico: «4K», «FHD», «DUAL».
  const RensiBadge(this.text, {super.key}) : _kind = _BadgeKind.neutral;

  /// «NUEVO».
  const RensiBadge.accent(this.text, {super.key}) : _kind = _BadgeKind.accent;

  /// «EN VIVO».
  const RensiBadge.live(this.text, {super.key}) : _kind = _BadgeKind.live;

  /// Nota con estrella: «7,4».
  const RensiBadge.rating(this.text, {super.key}) : _kind = _BadgeKind.rating;

  final String text;
  final _BadgeKind _kind;

  static double heightOf(BuildContext context) =>
      RensiFormFactor.of(context).isTv ? 18 : 16;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    // Sobre imagen: siempre los colores de la rampa oscura.
    final d = RensiColors.dark();
    final (bg, fg) = switch (_kind) {
      _BadgeKind.neutral || _BadgeKind.rating => (d.overVideo, d.text),
      _BadgeKind.accent => (c.accentInk, c.onAccent),
      _BadgeKind.live => (d.liveInk, Colors.white),
    };
    return Container(
      constraints: BoxConstraints(minHeight: heightOf(context)),
      padding: const EdgeInsets.symmetric(horizontal: 5),
      decoration: BoxDecoration(color: bg, borderRadius: RensiRadius.badgeAll),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_kind == _BadgeKind.rating)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 2),
              child: Icon(RensiIcons.favoriteOn, size: 12, color: d.gold),
            ),
          Text(
            text.toUpperCase(),
            // Un lector deletrea las mayúsculas y no ve la estrella.
            semanticsLabel: _kind == _BadgeKind.rating
                ? AppLocalizations.of(context)?.acc_rating(text) ?? text
                : text,
            maxLines: 1,
            style: RensiType.of(context).badge.copyWith(color: fg),
          ),
        ],
      ),
    );
  }
}
