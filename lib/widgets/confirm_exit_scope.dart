import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/services/recording_keep_alive.dart';
import 'package:rensi_iptv/utils/recording_text.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/tv/tv_field_traversal.dart';

/// Wraps a root TV screen with a confirm-before-exit guard.
///
/// On large screens (TV / desktop / landscape tablet) the system Back
/// button no longer drops the app straight to the launcher — instead
/// we surface a dialog asking the user whether they really want
/// to leave. On phones the wrapper is a no-op so touch users keep the
/// stock pop behaviour.
///
/// Wrap once at the body of every screen the navigation can land on
/// when the back stack is empty (PlaylistScreen, M3UHomeScreen,
/// XtreamCodeHomeScreen).
class ConfirmExitScope extends StatelessWidget {
  const ConfirmExitScope({
    super.key,
    required this.child,
    this.always = false,
    this.enabled = true,
  });

  /// También en el teléfono: para pantallas que no conviene cerrar a medias.
  final bool always;

  /// Falso mientras debajo haya algo a lo que volver: ATRÁS vuelve.
  final bool enabled;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!always && !ResponsiveHelper.isDesktopOrTV(context)) return child;
    return PopScope<Object?>(
      // We always own the pop — flipping canPop to false guarantees
      // onPopInvokedWithResult fires for every Back press, including
      // the case where this widget sits at the root of the navigator
      // stack and the framework would otherwise route Back to
      // SystemNavigator.pop.
      canPop: !enabled,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        // Cerrando la grabación para salir (o ya saliendo): ATRÁS no hace
        // nada, ni vuelve a preguntar.
        if (_saving || _leaving) return;
        // A vetoed pop is reported to EVERY PopScope of the route, not just to
        // the one that vetoed it: a text field closing its keyboard and this
        // guard would both react to one BACK. The innermost thing open wins.
        if (TvFieldTraversal.ownsBack) return;
        if (ModalRoute.of(context)?.isCurrent == false) return;
        if (View.of(context).viewInsets.bottom > 0) {
          await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
          return;
        }
        final confirmed = await _askConfirmation(context);
        if (confirmed == null || confirmed == false) return;
        // «Parar la grabación y salir»: primero se cierra el archivo.
        if (confirmed == 'stop') {
          if (!context.mounted || !await _stopThenLeave(context)) return;
        }
        await _leave();
      },
      child: child,
    );
  }

  static bool _saving = false;
  static bool _leaving = false;

  /// Entre pruebas: nada a medias.
  @visibleForTesting
  static void debugReset() => _saving = _leaving = false;

  /// Cuánto se espera, con «Guardando…» delante, a que la grabación se
  /// cierre antes de salir. El servicio tiene su propia paciencia (hasta
  /// minuto y medio si el relevo no suelta); pasada esta, no se sale: se
  /// quita la capa y se dice. Las pruebas lo acortan.
  @visibleForTesting
  static Duration savingPatience = const Duration(seconds: 100);

  /// Sale de la app, una sola vez por mucho que se pida.
  static Future<void> _leave() async {
    if (_leaving) return;
    _leaving = true;
    try {
      await SystemNavigator.pop();
    } finally {
      // En la TV el proceso puede seguir vivo: que se pueda volver a salir.
      _leaving = false;
    }
  }

  /// Cierra la grabación con «Guardando…» a pantalla completa: la capa se
  /// queda con el foco y con todas las teclas del mando hasta que termina.
  /// `false` si no terminó a tiempo (entonces no se sale, y se dice).
  static Future<bool> _stopThenLeave(BuildContext context) async {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    final loc = context.loc;
    final before = FocusManager.instance.primaryFocus;
    OverlayEntry? cover;
    if (overlay != null) {
      final themes = InheritedTheme.capture(from: context, to: overlay.context);
      cover = OverlayEntry(
        builder: (_) => themes.wrap(_SavingCover(text: loc.ret_rec_saving)),
      );
      overlay.insert(cover);
    }
    _saving = true;
    var done = true;
    try {
      await DvrService.instance.stop(null).timeout(savingPatience);
    } on TimeoutException {
      done = false;
    } catch (_) {
      // Pararla falló: no hay nada más que esperar; se sale.
    } finally {
      _saving = false;
      if (cover != null && cover.mounted) cover.remove();
    }
    if (done) return true;
    // No se cerró a tiempo: el mando vuelve a donde estaba y se dice.
    if (before != null && before.context != null) before.requestFocus();
    if (overlay != null && overlay.mounted) {
      RensiToast.show(overlay.context, loc.ret_rec_exit_slow, isError: true);
    }
    return false;
  }

  /// ¿Mantiene el sistema la grabación con la app cerrada? (El servicio de
  /// Android, confirmado en primer plano.) Las pruebas ponen lo suyo.
  @visibleForTesting
  static bool Function() keptAlive = () => RecordingKeepAlive.isProtected;

  /// false o null: quedarse. true: salir. 'stop': parar la grabación y salir.
  Future<Object?> _askConfirmation(BuildContext context) {
    final loc = context.loc;
    final dvr = DvrService.instance;
    // Grabando se dice qué pasa con la grabación: en la TV el aviso del
    // sistema no se ve, y salir no debe ser una sorpresa.
    final recording = dvr.isRecording;
    return showRensiDialog<Object>(
      context,
      title: loc.exit_confirm_title,
      message: !recording
          ? loc.exit_confirm_message
          : dvr.outlivesPlayer && keptAlive()
              ? loc.ret_rec_exit_keeps(recordingChannelLabel(loc))
              : loc.ret_rec_exit_cuts(recordingChannelLabel(loc)),
      actions: [
        RensiDialogAction(label: loc.cancel, value: false, autofocus: true),
        if (recording)
          RensiDialogAction(label: loc.ret_rec_exit_stop, value: 'stop'),
        RensiDialogAction(label: loc.exit_confirm_action, value: true),
      ],
    );
  }
}

/// «Guardando…» a pantalla completa mientras se cierra la grabación antes de
/// salir: no se va sola, se queda con el foco y se traga todas las teclas del
/// mando (OK, cruceta…) y los toques, para que no lleguen a lo de debajo.
/// (ATRÁS no llega como tecla sino como «volver»: lo para [ConfirmExitScope].)
class _SavingCover extends StatefulWidget {
  const _SavingCover({required this.text});
  final String text;

  @override
  State<_SavingCover> createState() => _SavingCoverState();
}

class _SavingCoverState extends State<_SavingCover> {
  final _focus = FocusNode(debugLabel: 'exit_saving_cover');

  @override
  void initState() {
    super.initState();
    _focus.requestFocus();
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    return Positioned.fill(
      key: const ValueKey('exit_saving_cover'),
      child: Focus(
        focusNode: _focus,
        autofocus: true,
        // Si algo de debajo recupera el foco, se le vuelve a quitar.
        onFocusChange: (has) {
          if (!has && mounted) _focus.requestFocus();
        },
        onKeyEvent: (_, __) => KeyEventResult.handled,
        child: AbsorbPointer(
          child: ColoredBox(
            color: c.scrimDialog,
            child: Center(
              child: Semantics(
                liveRegion: true,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: RensiSpace.s4, vertical: RensiSpace.s4),
                  decoration: BoxDecoration(
                    color: c.surface3,
                    borderRadius: RensiRadius.controlAll,
                    border: Border.all(color: c.hairline2),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      RensiLoadingDots(color: c.accentText),
                      const SizedBox(width: RensiSpace.s2),
                      Text(widget.text,
                          style: t.bodyStrong.copyWith(color: c.text)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
