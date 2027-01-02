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
          // Cerrar el archivo puede tardar (hasta un minuto): se dice, y
          // dura lo que dure; mientras, el mando no hace nada más.
          final overlay = context.mounted
              ? Overlay.maybeOf(context, rootOverlay: true)
              : null;
          OverlayEntry? saving;
          if (overlay != null) {
            final themes =
                InheritedTheme.capture(from: context, to: overlay.context);
            final text = context.loc.ret_rec_saving;
            saving = OverlayEntry(
              builder: (_) => themes.wrap(_SavingCover(text: text)),
            );
            overlay.insert(saving);
          }
          try {
            await DvrService.instance.stop(null);
          } finally {
            if (saving != null && saving.mounted) saving.remove();
          }
        }
        await SystemNavigator.pop();
      },
      child: child,
    );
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
/// salir: no se va sola ni deja pulsar nada debajo.
class _SavingCover extends StatelessWidget {
  const _SavingCover({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    return Positioned.fill(
      key: const ValueKey('exit_saving_cover'),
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
                    Text(text, style: t.bodyStrong.copyWith(color: c.text)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
