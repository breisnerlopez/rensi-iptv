// Puente entre el CastSenderController y el foreground service del casting.
// Se monta app-wide (junto al CastMiniController, bajo el provider). Escucha el
// controller: al entrar en casting arranca/actualiza el FGS (que mantiene vivo
// el proceso en segundo plano); al salir lo retira. Cubre TODAS las salidas
// (idle/stop/superseded/error/reconnect-agotado) porque el controller pasa
// siempre por el único embudo `_set()` que notifica. Rutea los botones de la
// notificación (play/pausa, detener) de vuelta al controller.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../controllers/cast_sender_controller.dart';
import '../../l10n/localization_extension.dart';
import '../../services/app_navigator.dart';
import '../../services/cast/cast_foreground_service.dart';
import '../../utils/responsive_helper.dart';
import 'cast_format.dart';

class CastForegroundBridge extends StatefulWidget {
  const CastForegroundBridge({super.key});

  @override
  State<CastForegroundBridge> createState() => _CastForegroundBridgeState();
}

class _CastForegroundBridgeState extends State<CastForegroundBridge> {
  CastSenderController? _controller;
  StreamSubscription<CastMessage>? _messages;
  String? _lastKey; // dedup: no llamar al plugin en cada notifyListeners

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final c = context.read<CastSenderController>();
    if (!identical(c, _controller)) {
      _controller?.removeListener(_sync);
      _controller = c..addListener(_sync);
      // Botones de la notificación → controller (mismos métodos que el
      // mini-control; `playPause` ya se blinda solo durante la reconexión).
      CastForegroundService.onAction = (id) {
        final ctrl = _controller;
        if (ctrl == null) return;
        switch (id) {
          case CastFgAction.playPause:
            ctrl.playPause();
          case CastFgAction.stop:
            ctrl.stopCasting();
          case CastFgAction.previous:
            ctrl.castPrevious();
          case CastFgAction.next:
            ctrl.castNextEpisode();
        }
      };
      unawaited(_messages?.cancel());
      _messages = c.messages.listen(_showMessage);
      // Si el sistema cerró la app a mitad de un envío, vuelve a engancharse.
      if (!ResponsiveHelper.isTelevisionDevice) unawaited(c.reattach());
      _sync();
    }
  }

  void _showMessage(CastMessage m) {
    final root = appNavigatorKey.currentContext;
    if (root == null || !root.mounted) return;
    final loc = root.loc;
    ScaffoldMessenger.maybeOf(root)?.showSnackBar(SnackBar(
        content: Text(switch (m.kind) {
      CastMessageKind.superseded => loc.cst_superseded(
          m.by.isEmpty ? loc.cst_other_phone : m.by, m.device),
      CastMessageKind.configAccepted => loc.cst_config_ok,
      CastMessageKind.configRejected => loc.cst_config_rejected,
      CastMessageKind.answerOnTv => loc.cst_answer_on_tv,
      CastMessageKind.needsWifi => loc.cast_need_wifi,
      CastMessageKind.notSent => loc.cast_send_failed,
      CastMessageKind.refusedParental => loc.pta_refused_parental,
      CastMessageKind.refusedLocked => loc.pta_refused_locked,
      CastMessageKind.refusedBusy => loc.pta_refused_busy,
    })));
  }

  void _sync() {
    final c = _controller;
    if (c == null || !mounted) return;
    if (!c.isCasting) {
      if (_lastKey != null) {
        _lastKey = null;
        CastForegroundService.stop();
      }
      return;
    }
    final loc = context.loc;
    final title = castTitleLine(loc, c.media);
    final device = c.device?.name ?? '';
    final playing = c.isTvPlaying;
    // Solo tocar el plugin cuando cambia algo que afecta la notificación.
    final text = castStatusText(loc, c, device);
    final queue = c.canCastNextEpisode && c.canCastPrevious;
    final key = '$playing|$title|$text|$queue';
    if (key == _lastKey) return;
    _lastKey = key;
    CastForegroundService.startOrUpdate(
      title: title.isEmpty ? loc.cast_active : title,
      text: text,
      playing: playing,
      playLabel: loc.play,
      pauseLabel: loc.pause,
      stopLabel: loc.cst_stop,
      previousLabel: queue ? loc.cst_previous : null,
      nextLabel: queue ? loc.cst_next : null,
    );
  }

  @override
  void dispose() {
    _controller?.removeListener(_sync);
    CastForegroundService.onAction = null;
    unawaited(_messages?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
