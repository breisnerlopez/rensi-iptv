// La grabación sigue aunque se salga del reproductor. Esto, puesto sobre toda
// la app, es lo que lo mantiene a la vista: la marca «REC» con lo que lleva en
// cualquier pantalla, y el aviso si se para sola cuando nadie la está viendo.
// En el reproductor del canal que se graba no sale: allí ya está su marca.
import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/components/overlays.dart';
import 'package:rensi_iptv/design/components/buttons.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/utils/recording_text.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_recording_mark.dart';

/// «¿Parar la grabación de {canal}?» Verdadero si se paró.
Future<bool> askStopRecording(BuildContext context) async {
  final dvr = DvrService.instance;
  if (!dvr.isRecording) return false;
  final loc = context.loc;
  // Donde avisar después, aunque la pantalla que pregunta ya no esté.
  final where = Overlay.maybeOf(context, rootOverlay: true) ??
      appNavigatorKey.currentState?.overlay;
  final sure = await showRensiDialog<bool>(
    context,
    title: loc.ret_rec_stop_confirm(dvr.recordingChannel),
    message: loc.ret_rec_stop_confirm_body,
    actions: [
      RensiDialogAction(
          label: loc.dvr_stop,
          value: true,
          style: RensiButtonStyle.primary,
          autofocus: true),
      RensiDialogAction(label: loc.ret_rec_keep_going, value: false),
    ],
  );
  if (sure != true || !dvr.isRecording) return false;
  final saved = await dvr.stop(null);
  if (where != null && where.mounted) {
    final l = where.context.loc;
    RensiToast.show(where.context, saved != null ? l.ret_rec_saved : l.dvr_failed,
        isError: saved == null);
  }
  return true;
}

class RecordingBridge extends StatefulWidget {
  const RecordingBridge({super.key, this.now = DateTime.now});

  /// El reloj de la marca (las pruebas llevan el suyo).
  final DateTime Function() now;

  @override
  State<RecordingBridge> createState() => _RecordingBridgeState();
}

class _RecordingBridgeState extends State<RecordingBridge> {
  final _dvr = DvrService.instance;
  late final _changes = Listenable.merge([_dvr.since, _dvr.presenter]);

  @override
  void initState() {
    super.initState();
    _dvr.onStoppedApart = _stopped;
    _changes.addListener(_changed);
  }

  @override
  void dispose() {
    _changes.removeListener(_changed);
    if (_dvr.onStoppedApart == _stopped) _dvr.onStoppedApart = null;
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  /// Se paró sola sin reproductor delante: se dice sobre la pantalla que haya.
  void _stopped(DvrProblem problem, String? saved) {
    final overlay = appNavigatorKey.currentState?.overlay;
    if (overlay == null || !overlay.mounted) return;
    RensiToast.show(overlay.context,
        recordingStopText(overlay.context.loc, problem, saved),
        isError: recordingStopIsError(problem, saved));
  }

  Future<void> _tap() async {
    final where = appNavigatorKey.currentState?.overlay;
    if (where != null && where.mounted) await askStopRecording(where.context);
  }

  @override
  Widget build(BuildContext context) {
    final since = _dvr.since.value;
    if (since == null || _dvr.presenter.value != null) {
      return const SizedBox.shrink();
    }
    final loc = context.loc;
    final mark = TvRecordingMark(
      key: const ValueKey('recording_global_mark'),
      since: since,
      label: loc.ret_rec,
      spoken: loc.ret_rec_sr_recording,
      now: widget.now,
    );
    final safe = MediaQuery.paddingOf(context);
    return PositionedDirectional(
      top: safe.top + 8,
      end: 16,
      // Con mando no se enfoca (no se cuela en el recorrido de ninguna
      // pantalla): se para desde «Grabaciones». Con el dedo, tocarla pregunta.
      child: ResponsiveHelper.isTelevisionDevice
          ? IgnorePointer(child: mark)
          : Semantics(
              button: true,
              child: GestureDetector(
                  behavior: HitTestBehavior.opaque, onTap: _tap, child: mark),
            ),
    );
  }
}
