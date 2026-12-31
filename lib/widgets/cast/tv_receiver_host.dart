// Arranca el receptor de casting cuando la app corre en Android TV y expone su
// estado a la interfaz. El receptor en sí es CastReceiverRuntime, que sobrevive a
// este widget: al cambiar de lista la ruta raíz se reemplaza y la TV debe seguir
// escuchando. En móvil y tableta este widget es transparente.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../utils/responsive_helper.dart';
import 'cast_receiver_runtime.dart';

export '../../services/cast/cast_history_link.dart'
    show castHistoryPlaylistId, mergeAndReplyHistorySync;
export 'cast_receiver_runtime.dart'
    show
        ReceiverStatus,
        maybePersistStandaloneCreds,
        shouldWipeStandaloneOnBoot;

/// Exposes the receiver's [ReceiverStatus] (+ whether a start attempt is in
/// flight) and a retry hook to descendants.
///
/// Both values travel in one record because an `InheritedNotifier` tracks a
/// single `Listenable`: the status pill hides Retry while an attempt runs.
class TvReceiverStatusScope
    extends InheritedNotifier<ValueNotifier<(ReceiverStatus, bool)>> {
  const TvReceiverStatusScope({
    super.key,
    required ValueNotifier<(ReceiverStatus, bool)> status,
    required this.deviceName,
    required this.onRetry,
    required super.child,
  }) : super(notifier: status);

  final String deviceName;
  final VoidCallback onRetry;

  static TvReceiverStatusScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TvReceiverStatusScope>();

  ReceiverStatus get status => notifier!.value.$1;

  /// True while a start/Retry attempt is in flight.
  bool get starting => notifier!.value.$2;
}

class TvReceiverHost extends StatefulWidget {
  const TvReceiverHost(
      {super.key,
      required this.child,
      this.deviceName = 'Rensi TV',
      this.runtime});
  final Widget child;

  /// Nombre de respaldo si no se conoce el modelo de la TV.
  final String deviceName;

  /// Receptor a usar; por defecto el único del proceso.
  final CastReceiverRuntime? runtime;

  @override
  State<TvReceiverHost> createState() => _TvReceiverHostState();
}

class _TvReceiverHostState extends State<TvReceiverHost> {
  late final CastReceiverRuntime _runtime =
      widget.runtime ?? CastReceiverRuntime.instance;
  late final ValueNotifier<(ReceiverStatus, bool)> _status =
      ValueNotifier((_runtime.status, _runtime.starting));

  @override
  void initState() {
    super.initState();
    _runtime.addListener(_sync);
    if (ResponsiveHelper.isTelevisionDevice) {
      unawaited(_runtime.ensureStarted(fallbackName: widget.deviceName));
    }
  }

  void _sync() => _status.value = (_runtime.status, _runtime.starting);

  @override
  void dispose() {
    _runtime.removeListener(_sync);
    _status.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TvReceiverStatusScope(
        status: _status,
        deviceName: _runtime.deviceName.isEmpty
            ? widget.deviceName
            : _runtime.deviceName,
        onRetry: () =>
            unawaited(_runtime.start(fallbackName: widget.deviceName)),
        child: widget.child,
      );
}
