// Los avisos de «Enviar a…» / «Traer aquí» en el aparato que NO lo pidió:
// «Recibido de {aparato}: {título}» con «Deshacer», y «Ahora se ve en
// {aparato}. Aquí se ha parado.» con «Seguir aquí».
//
// Nunca toman el foco: un OK que iba a otra cosa no puede deshacer ni traer
// nada. Con el mando, la acción se alcanza a propósito (el aviso dice cómo) y
// está repetida en las opciones del reproductor; con el dedo, se toca. Duran
// 10 s; con un lector de pantalla activo no caducan solos.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';

import '../../l10n/localization_extension.dart';
import '../../screens/devices/conectar_movil_model.dart' show isTvSession;
import '../../services/app_navigator.dart';
import '../../services/commands/areas/text_commands.dart';
import '../../services/local_hub/hub_sessions.dart';
import 'cast_receiver_runtime.dart';
import 'handoff_host.dart';
import 'handoff_sheet.dart';
import 'paste_offer.dart';

enum HandoffPendingKind { undo, keepHere }

/// La acción de un aviso mientras sigue disponible («Deshacer», «Seguir
/// aquí»), para repetirla donde el mando llega: las opciones del reproductor.
class HandoffPending {
  HandoffPending(this.kind, this.device, this.title, this._run);
  final HandoffPendingKind kind;
  final String device;
  final String title;
  final Future<void> Function() _run;
}

class AppHandoffNotices implements HandoffNotices {
  AppHandoffNotices({
    OverlayState? Function()? overlay,
    this.showFor = const Duration(seconds: 10),
    this.actionFor = const Duration(minutes: 2),
  }) : _overlay = overlay ??
            (() => appNavigatorKey.currentState?.overlay);

  static AppHandoffNotices instance = AppHandoffNotices();

  /// Desde ahora los avisos del envío entre aparatos los pinta esto, y se
  /// avisa (3 s, sin foco) cuando un teléfono se conecta a esta TV.
  static void install({CastReceiverRuntime? runtime}) {
    AppHandoffHost.notices = instance;
    final r = runtime ?? CastReceiverRuntime.instance;
    // «Pasar a la otra TV» pedido desde la página o el móvil.
    registerHandoffSendArea();
    // La página del navegador que trae la app: sin cargarla, su puerta
    // contesta 404 y «Conectar el móvil» no ofrece el QR.
    if (!_pagesHooked) {
      _pagesHooked = true;
      CastReceiverRuntime.beforeStart
          .add((runtime) => unawaited(runtime.loadCompanionPages()));
    }
    // Pegar desde el móvil o la web: solo con OK aquí, con el mando.
    RemoteTextTargets.confirmOffer = (o) => PasteOffers.ask(
        PasteOffer(
            from: o.from,
            label: o.label,
            secret: o.secret,
            length: o.length,
            preview: o.preview),
        timeout: RemoteTextTargets.offerTimeout);
    _withdrawnSub?.cancel();
    _withdrawnSub =
        RemoteTextTargets.offerWithdrawn.listen((_) => PasteOffers.withdraw());
    _noticesSub?.cancel();
    _noticesSub = r.sessions.notices.listen((n) {
      switch (n.kind) {
        case HubNotice.connected:
          // Las teles no: su aviso es el de lo que envían.
          final s = r.sessions.byId(n.id);
          if (s == null || isTvSession(s) || n.name.isEmpty) return;
          instance
              .info((c) => c.loc.env_phone_connected(handoffName(n.name)));
        case HubNotice.refused:
          instance.info(
              (c) => c.loc.env_phone_refused(c.loc.env_phone_title));
      }
    });
  }

  static bool _pagesHooked = false;
  static StreamSubscription<HubNotice>? _noticesSub;
  static StreamSubscription<void>? _withdrawnSub;

  final OverlayState? Function() _overlay;

  /// Cuánto se ve el aviso.
  final Duration showFor;

  /// Cuánto sigue disponible su acción en las opciones del reproductor.
  final Duration actionFor;

  /// La acción disponible ahora, o null.
  final ValueNotifier<HandoffPending?> pending = ValueNotifier(null);

  OverlayEntry? _entry;
  Timer? _hide;
  Timer? _expire;

  void _offer(HandoffPending? p) {
    _expire?.cancel();
    pending.value = p;
    if (p != null) {
      _expire = Timer(actionFor, () {
        if (identical(pending.value, p)) pending.value = null;
      });
    }
  }

  /// Hace la acción pendiente (una sola vez) y quita el aviso.
  Future<void> run(HandoffPending p) async {
    if (!identical(pending.value, p)) return;
    _offer(null);
    dismiss();
    await p._run();
  }

  /// Quita el aviso de la pantalla (la acción sigue en las opciones).
  void dismiss() {
    _hide?.cancel();
    _hide = null;
    final entry = _entry;
    _entry = null;
    if (entry != null && entry.mounted) entry.remove();
  }

  /// Olvida el aviso y su acción: lo que anunciaba ya no está.
  void clear() {
    _offer(null);
    dismiss();
  }

  /// Un aviso corto sin acción («Móvil conectado», «Escribiendo desde…»):
  /// 3 s, sin mover el foco ni tapar la acción de otro aviso pendiente.
  void info(String Function(BuildContext) text,
          {Duration showFor = const Duration(seconds: 3)}) =>
      _show(text: text, showFor: showFor, keepPending: true);

  void _show({
    required String Function(BuildContext) text,
    String Function(BuildContext)? detail,
    HandoffPending? action,
    Duration? showFor,
    bool keepPending = false,
  }) {
    dismiss();
    if (!keepPending) _offer(action);
    final overlay = _overlay();
    if (overlay == null || !overlay.mounted) return;
    final entry = _entry = OverlayEntry(
      builder: (context) => RensiTextScale(
        child: HandoffNoticeBar(
          text: text(context),
          detail: detail?.call(context),
          action: action,
          onAction: action == null ? null : () => run(action),
          onGone: dismiss,
        ),
      ),
    );
    overlay.insert(entry);
    // Quien usa un lector de pantalla decide cuándo se va.
    final reading =
        MediaQuery.maybeAccessibleNavigationOf(overlay.context) ?? false;
    if (!reading) {
      _hide = Timer(showFor ?? this.showFor, () {
        if (identical(_entry, entry)) dismiss();
      });
    }
  }

  @override
  void received({
    required String from,
    required String title,
    required bool live,
    required Future<void> Function() undo,
  }) {
    _show(
      text: (c) => title.isEmpty
          ? c.loc.env_received_from(handoffName(from))
          : c.loc.env_received(handoffName(from), title),
      detail: live ? (c) => c.loc.env_live_note : null,
      action: HandoffPending(HandoffPendingKind.undo, from, title, undo),
    );
  }

  @override
  void movedAway({
    required String to,
    required String title,
    required Future<void> Function() keepHere,
  }) {
    _show(
      text: (c) => c.loc.env_moved_to(handoffName(to)),
      detail: title.isEmpty ? null : (c) => title,
      action: HandoffPending(HandoffPendingKind.keepHere, to, title,
          () => _bringBack(to, keepHere)),
    );
  }

  /// «Seguir aquí»: lo vuelve a traer del aparato que lo tiene, para que él
  /// lo suelte. Si ese aparato no está entre los conocidos, se reabre aquí.
  Future<void> _bringBack(String to, Future<void> Function() reopen) async {
    final context = appNavigatorKey.currentState?.context;
    final known = [
      for (final t in HandoffTargets.known)
        if (t.name == to) t
    ];
    if (context == null || !context.mounted || known.length != 1) {
      return reopen();
    }
    await showHandoffSheet(context, target: known.single);
  }

  @override
  void pinAsked({required String from, required String title}) {
    // Sin el título: lo que pide PIN es justo lo que no se enseña a quien
    // pase por delante.
    _show(
      text: (c) => c.loc.env_received_from(handoffName(from)),
      detail: (c) => c.loc.env_here_parental,
    );
  }
}

/// El aviso: arriba, sin tapar los controles ni los subtítulos, y fuera del
/// recorrido del mando.
class HandoffNoticeBar extends StatelessWidget {
  const HandoffNoticeBar({
    super.key,
    required this.text,
    this.detail,
    this.action,
    this.onAction,
    this.onGone,
  });
  final String text;
  final String? detail;
  final HandoffPending? action;
  final VoidCallback? onAction;
  final VoidCallback? onGone;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final m = RensiMetrics.of(context);
    final action = this.action;
    final label = switch (action?.kind) {
      HandoffPendingKind.undo => loc.env_undo,
      HandoffPendingKind.keepHere => loc.env_stay_here,
      null => null,
    };
    // Con el mando no hay botón que enfocar: se dice cómo llegar a la acción.
    final how = switch (action?.kind) {
      HandoffPendingKind.undo => loc.env_undo_how,
      HandoffPendingKind.keepHere => loc.env_stay_here_how(loc.env_bring),
      null => null,
    };
    final spoken = [text, if (detail != null) detail!, if (m.isTv && how != null) how]
        .join('. ');
    return SafeArea(
      child: Align(
        alignment: AlignmentDirectional.topEnd,
        child: Padding(
          padding: EdgeInsets.all(m.marginV),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            // Ni el mando ni el teclado entran aquí: solo el dedo.
            child: ExcludeFocus(
              child: Semantics(
                container: true,
                liveRegion: true,
                label: spoken,
                onDismiss: onGone,
                child: Material(
                  key: const ValueKey('enviar:aviso'),
                  color: c.surface2,
                  borderRadius: RensiRadius.containerAll,
                  elevation: 6,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: RensiSpace.s4, vertical: RensiSpace.s3),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ExcludeSemantics(
                          child: Icon(RensiIcons.castOn, color: c.accentText),
                        ),
                        const SizedBox(width: RensiSpace.s3),
                        Flexible(
                          child: ExcludeSemantics(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(text,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style:
                                        t.bodyStrong.copyWith(color: c.text)),
                                if (detail != null)
                                  Text(detail!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style:
                                          t.caption.copyWith(color: c.text2)),
                                if (m.isTv && how != null)
                                  Padding(
                                    padding: const EdgeInsets.only(
                                        top: RensiSpace.s1),
                                    child: Text(how,
                                        key: const ValueKey('enviar:aviso:como'),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: t.caption
                                            .copyWith(color: c.accentText)),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        if (!m.isTv && label != null) ...[
                          const SizedBox(width: RensiSpace.s3),
                          RensiButton(
                            key: const ValueKey('enviar:aviso:accion'),
                            label: label,
                            style: RensiButtonStyle.secondary,
                            onPressed: onAction,
                          ),
                        ],
                      ],
                    ),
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
