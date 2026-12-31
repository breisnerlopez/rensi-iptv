import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/widgets/player/opening_status.dart';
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

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final retry = (loc.cast_retry, onRetry);
    final play = (loc.prebuffer_play_now, onPlayNow);
    final (main, other) = noResponse ? (retry, play) : (play, retry);
    return PlayerOpeningStatus(
      icon: RensiIcons.offline,
      message: noResponse ? loc.dec_no_response : loc.prebuffer_too_slow,
      actions: TvOverlayActions(
        ring: false,
        returnFocusTo: returnFocusTo,
        onOtherKey: onOtherKey,
        primary: (node) =>
            PlayerOpeningStatus.action(main.$1, main.$2, node: node),
        secondary:
            PlayerOpeningStatus.action(other.$1, other.$2, primary: false),
      ),
    );
  }
}
