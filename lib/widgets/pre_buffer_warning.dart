import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:rensi_iptv/widgets/tv/tv_overlay_actions.dart';

/// Aviso a pantalla completa cuando el video no arranca: conexión lenta (medida)
/// o servidor que no responde. El foco inicial cae en lo que más ayuda: con
/// conexión lenta, ver ya; si no hubo respuesta no hay nada que ver y toca
/// reintentar.
class PreBufferWarning extends StatelessWidget {
  const PreBufferWarning({
    super.key,
    required this.noResponse,
    required this.onRetry,
    required this.onPlayNow,
    this.returnFocusTo,
    this.onOtherKey,
  });

  final bool noResponse;
  final VoidCallback onRetry;
  final VoidCallback onPlayNow;
  final FocusNode? returnFocusTo;
  final KeyEventResult Function(FocusNode node, KeyEvent event)? onOtherKey;

  // Va sobre el video: oscuro también con el tema claro.
  @override
  Widget build(BuildContext context) =>
      RensiDarkScope(child: Builder(builder: _build));

  Widget _build(BuildContext context) {
    final c = RensiColors.of(context);
    final loc = context.loc;
    final retry = (loc.cast_retry, onRetry);
    final play = (loc.prebuffer_play_now, onPlayNow);
    final (main, other) = noResponse ? (retry, play) : (play, retry);
    const padding = EdgeInsets.symmetric(vertical: 13);
    return Container(
      // Opaco: detrás puede haber otra pantalla de error.
      color: c.bg,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(RensiIcons.offline, color: c.error, size: 46),
          const SizedBox(height: 16),
          Text(
            noResponse ? loc.dec_no_response : loc.prebuffer_too_slow,
            textAlign: TextAlign.center,
            style: TextStyle(
                color: c.text,
                fontSize: AppThemes.tenFoot(context, 17),
                fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 22),
          TvOverlayActions(
            returnFocusTo: returnFocusTo,
            onOtherKey: onOtherKey,
            primary: (node) => SizedBox(
              width: 260,
              child: FilledButton(
                focusNode: node,
                style: FilledButton.styleFrom(
                    backgroundColor: c.accent,
                    foregroundColor: c.onAccent,
                    padding: padding),
                onPressed: main.$2,
                child: Text(main.$1),
              ),
            ),
            secondary: SizedBox(
              width: 260,
              child: TextButton(
                style: TextButton.styleFrom(
                    foregroundColor: c.text2, padding: padding),
                onPressed: other.$2,
                child: Text(other.$1),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
