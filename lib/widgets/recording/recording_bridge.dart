// La grabación sigue aunque se salga del reproductor. Esto, puesto sobre toda
// la app, es lo que lo mantiene a la vista: la marca «REC» con lo que lleva en
// cualquier pantalla, y el aviso si se para sola cuando nadie la está viendo.
// En el reproductor del canal que se graba no sale: allí ya está su marca.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/components/overlays.dart';
import 'package:rensi_iptv/design/components/buttons.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/dvr/recording_gate.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/services/recording_keep_alive.dart';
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
    title: loc.ret_rec_stop_confirm(recordingChannelLabel(loc)),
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

/// Lo que «Grabar» pone sobre toda la app. Con la compuerta apagada, nada:
/// ni marca, ni quien arranque el servicio de Android.
List<Widget> recordingLayers() =>
    RecordingGate.on ? const [RecordingBridge()] : const [];

/// [recordingLayers], en su sitio sobre la app.
class RecordingLayers extends StatelessWidget {
  const RecordingLayers({super.key});

  @override
  Widget build(BuildContext context) {
    final layers = recordingLayers();
    return layers.isEmpty ? const SizedBox.shrink() : layers.single;
  }
}

class RecordingBridge extends StatefulWidget {
  const RecordingBridge({
    super.key,
    this.now = DateTime.now,
    this.keepAlive = const RecordingKeepAlive(),
  });

  /// El servicio de Android que mantiene viva la app mientras se graba (aviso
  /// fijo «Grabando · Parar»). Las pruebas ponen uno falso.
  final RecordingKeepAlive keepAlive;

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
    _dvr.onNotice = _notice;
    _changes.addListener(_changed);
    _dvr.since.addListener(_keep);
    _dvr.idle.addListener(_keep);
    // «Parar» en el aviso del sistema (o su tope de horas).
    _stopAsked = widget.keepAlive.stopRequested.listen((_) => _stopFromNotice());
    // El sistema dejó de mantenerla (tarea quitada, «Detener»): se dice.
    _lost = widget.keepAlive.lost.listen((_) => _tellNotKept());
    _keep();
  }

  StreamSubscription<void>? _stopAsked, _lost;

  void _tellNotKept() {
    final overlay = appNavigatorKey.currentState?.overlay;
    if (!_dvr.isRecording || overlay == null || !overlay.mounted) return;
    RensiToast.show(overlay.context, overlay.context.loc.rks_not_kept,
        isError: true);
  }
  Timer? _refresh;
  bool _kept = false;

  /// Ya se dijo una vez que los avisos están desactivados.
  static bool _toldNoNotice = false;

  /// Empieza o acaba una grabación: el servicio arranca o se suelta.
  Future<void> _keep() async {
    final since = _dvr.since.value;
    final keep = widget.keepAlive;
    if (since == null) {
      _refresh?.cancel();
      _refresh = null;
      // El servicio no se suelta hasta que el archivo está cerrado y su
      // ficha escrita: sin actividad, soltarlo apaga el motor enseguida.
      if (!_dvr.idle.value) return;
      if (_kept) {
        _kept = false;
        await keep.stop();
      }
      return;
    }
    if (_kept) return;
    _kept = true;
    // En la TV los avisos no se ven de ninguna manera: no se pide permiso.
    final seen = ResponsiveHelper.isTelevisionDevice ||
        await keep.askNotifications();
    final ok = await keep.start(
        count: 1, seconds: widget.now().difference(since).inSeconds);
    if (_dvr.since.value == null) {
      // Se paró mientras arrancaba: se suelta cuando acabe de cerrar.
      if (_dvr.idle.value) {
        _kept = false;
        await keep.stop();
      }
      return;
    }
    _refresh = Timer.periodic(const Duration(seconds: 30), (_) {
      final begun = _dvr.since.value;
      if (begun == null) return;
      unawaited(keep.update(
          count: 1, seconds: widget.now().difference(begun).inSeconds));
    });
    final overlay = appNavigatorKey.currentState?.overlay;
    if (overlay == null || !overlay.mounted) return;
    final loc = overlay.context.loc;
    if (!ok) {
      RensiToast.show(overlay.context, loc.rks_not_kept, isError: true);
    } else if (!seen && !_toldNoNotice) {
      _toldNoNotice = true;
      RensiToast.show(overlay.context, loc.rks_no_notice);
    }
  }

  Future<void> _stopFromNotice() async {
    if (!_dvr.isRecording) return widget.keepAlive.stop();
    final saved = await _dvr.stop(null);
    final overlay = appNavigatorKey.currentState?.overlay;
    if (overlay == null || !overlay.mounted) return;
    final loc = overlay.context.loc;
    RensiToast.show(overlay.context, saved != null ? loc.ret_rec_saved : loc.dvr_failed,
        isError: saved == null);
  }

  @override
  void dispose() {
    _changes.removeListener(_changed);
    _dvr.since.removeListener(_keep);
    _dvr.idle.removeListener(_keep);
    unawaited(_stopAsked?.cancel());
    unawaited(_lost?.cancel());
    _refresh?.cancel();
    if (_kept) unawaited(widget.keepAlive.stop());
    if (_dvr.onStoppedApart == _stopped) _dvr.onStoppedApart = null;
    if (_dvr.onNotice == _notice) _dvr.onNotice = null;
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  /// A la grabación le falta algo de lo ya visto: se dice una vez, en el
  /// momento (y queda apuntado en su fila).
  void _notice(String motivo) {
    final overlay = appNavigatorKey.currentState?.overlay;
    if (overlay == null || !overlay.mounted) return;
    final loc = overlay.context.loc;
    final text = switch (motivo) {
      'salto' => loc.ret_rec_gap,
      'copia_incompleta' => loc.ret_rec_partial,
      _ => null,
    };
    if (text != null) RensiToast.show(overlay.context, text, isError: true);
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
