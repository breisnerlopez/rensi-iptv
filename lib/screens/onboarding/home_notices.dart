import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/screens/settings/settings_gate.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/diagnostics/diagnostics_boot.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/diagnostics/diagnostics_screen.dart';
import 'package:rensi_iptv/screens/tmdb_onboarding_screen.dart';
import 'package:rensi_iptv/screens/trakt/trakt_connect_screen.dart';
import 'package:rensi_iptv/services/tmdb_credentials_service.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';
import 'package:rensi_iptv/update/update_controller.dart';
import 'package:rensi_iptv/update/update_screen.dart';

/// Algo que se puede configurar más tarde (Trakt, Drive, botones del mando…).
@immutable
class SetupTask {
  const SetupTask({
    required this.id,
    required this.icon,
    required this.title,
    required this.isDone,
    required this.open,
  });

  final String id, title;
  final IconData icon;
  final Future<bool> Function() isDone;
  final Widget Function(BuildContext context) open;
}

/// El aviso del Inicio, uno como mucho y por este orden: Rensi se cerró,
/// Trakt cerró la sesión, vistos de Trakt pendientes de una versión anterior,
/// versión nueva, novedades, y «Completa tu configuración». Sin nada que decir
/// no ocupa sitio.
class HomeNotices extends StatefulWidget {
  const HomeNotices({
    super.key,
    this.tasks = const [],
    this.updater,
    this.trakt,
    this.padding,
  });

  /// Lo que añaden otros módulos a «Completa tu configuración». La clave de
  /// TMDb ya viene puesta.
  final List<SetupTask> tasks;
  final UpdateController? updater;
  final TraktService? trakt;

  /// Alrededor de la tarjeta; por defecto, los márgenes de la pantalla.
  final EdgeInsetsGeometry? padding;

  @override
  State<HomeNotices> createState() => _HomeNoticesState();
}

class _HomeNoticesState extends State<HomeNotices> {
  late final _updater = widget.updater ?? UpdateController.instance;
  late final _trakt = widget.trakt ?? TraktService.instance;
  List<SetupTask> _pending = const [];
  bool _dismissed = true;
  bool _visible = false;

  /// Hasta volver a abrir la app; en Ajustes sigue a la vista.
  bool _reconnectHidden = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Una cuenta se conecta también desde Ajustes: se mira al volver al Inicio.
    final visible = TickerMode.of(context);
    if (visible && !_visible) unawaited(_loadTasks());
    _visible = visible;
  }

  Future<void> _loadTasks() async {
    final all = [
      SetupTask(
        id: 'tmdb',
        icon: RensiIcons.movies,
        title: context.loc.dia_task_tmdb,
        isDone: TmdbCredentialsService.hasStoredCredential,
        open: (context) =>
            // Es un ajuste: si Ajustes pide el PIN, aquí también.
            SettingsGate(
          child:
              TmdbOnboardingScreen(onDone: () => Navigator.of(context).pop()),
        ),
      ),
      ...widget.tasks,
    ];
    final dismissed = await UserPreferences.getSetupCardDismissed();
    final pending = <SetupTask>[];
    if (!dismissed) {
      for (final t in all) {
        try {
          if (!await t.isDone()) pending.add(t);
        } catch (_) {
          // No se sabe: mejor no insistir.
        }
      }
    }
    if (mounted) {
      setState(() {
        _pending = pending;
        _dismissed = dismissed;
      });
    }
  }

  /// La tarjeta va a desaparecer: el foco baja antes al contenido de debajo,
  /// para que el mando no se quede sin nada seleccionado.
  void _leaveCard() => FocusManager.instance.primaryFocus?.focusInDirection(
    TraversalDirection.down,
  );

  FutureOr<void> _closing(FutureOr<void> Function() action) {
    _leaveCard();
    return action();
  }

  Future<void> _openTask(SetupTask task) async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: task.open));
    if (mounted) await _loadTasks();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([DiagnosticsBoot.crash, _updater, _trakt]),
    builder: (context, _) {
      final loc = context.loc;
      if (DiagnosticsBoot.crash.value != null) {
        return _NoticeCard(
          padding: widget.padding,
          id: 'cierre',
          icon: RensiIcons.warning,
          title: loc.dia_crash_title,
          body: loc.dia_crash_body,
          actions: [
            (
              loc.dia_crash_report,
              () async {
                final done = DiagnosticsBoot.dismissCrash;
                await Navigator.of(
                  context,
                ).push(DiagnosticsScreen.route(initial: 'export'));
                _leaveCard();
                await done();
              },
            ),
            (loc.dia_dismiss, () => _closing(DiagnosticsBoot.dismissCrash)),
          ],
        );
      }
      if (_trakt.status == TraktStatus.needsReconnect && !_reconnectHidden) {
        return _NoticeCard(
          padding: widget.padding,
          id: 'trakt_sesion',
          icon: RensiIcons.warning,
          title: loc.trk_title,
          body: loc.trk_reconnect_sub,
          actions: [
            (
              loc.trk_reconnect,
              () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => SettingsGate(
                    child: TraktConnectScreen(service: _trakt),
                  ),
                ),
              ),
            ),
            (
              loc.dia_dismiss,
              () => _closing(() => setState(() => _reconnectHidden = true)),
            ),
          ],
        );
      }
      if (_trakt.asksSendOff) {
        return _NoticeCard(
          padding: widget.padding,
          id: 'trakt_envio',
          icon: RensiIcons.history,
          title: loc.trk_send_off_q,
          body: loc.trk_send_off_body,
          actions: [
            (
              loc.trk_send_off_keep,
              () => _closing(() => _trakt.answerSendOff(turnOn: false)),
            ),
            (
              loc.trk_send_off_on,
              () => _closing(() => _trakt.answerSendOff(turnOn: true)),
            ),
          ],
        );
      }
      if (_trakt.isConnected && _trakt.heldCount > 0) {
        return _NoticeCard(
          padding: widget.padding,
          id: 'trakt',
          icon: RensiIcons.history,
          title: loc.trk_held_q(_trakt.heldCount),
          body: loc.trk_held_body,
          actions: [
            (
              loc.trk_held_discard,
              () => _closing(() => _trakt.answerHeld(send: false)),
            ),
            (
              loc.trk_review_send,
              () => _closing(() => _trakt.answerHeld(send: true)),
            ),
          ],
        );
      }
      if (_updater.stage == UpdateStage.available ||
          _updater.stage == UpdateStage.ready) {
        return _NoticeCard(
          padding: widget.padding,
          id: 'version',
          icon: RensiIcons.refresh,
          title: loc.dia_update_toast('${_updater.release?.version ?? ''}'),
          body: loc.dia_update_card_body,
          actions: [
            (
              loc.dia_view,
              () => Navigator.of(context).push(UpdateScreen.route()),
            ),
            (loc.dia_up_skip, () => _closing(_updater.skip)),
          ],
        );
      }
      if (_updater.justUpdated) {
        return _NoticeCard(
          padding: widget.padding,
          id: 'novedades',
          icon: RensiIcons.check,
          title: loc.dia_updated_to('${_updater.installed?.version ?? ''}'),
          body: loc.dia_updated_body,
          actions: [
            (loc.dia_whats_new, () => showWhatsNew(context, updater: _updater)),
            (loc.dia_dismiss, () => _closing(_updater.dismissWhatsNew)),
          ],
        );
      }
      if (_dismissed || _pending.isEmpty) return const SizedBox.shrink();
      return _NoticeCard(
        padding: widget.padding,
        id: 'configurar',
        icon: RensiIcons.settings,
        title: loc.dia_setup_title,
        body: loc.dia_setup_body,
        actions: [
          for (final t in _pending) (t.title, () => _openTask(t)),
          (
            loc.dia_dismiss,
            () async {
              _leaveCard();
              await UserPreferences.setSetupCardDismissed(true);
              if (mounted) setState(() => _dismissed = true);
            },
          ),
        ],
      );
    },
  );
}

class _NoticeCard extends StatefulWidget {
  const _NoticeCard({
    required this.padding,
    required this.id,
    required this.icon,
    required this.title,
    required this.body,
    required this.actions,
  });

  final EdgeInsetsGeometry? padding;
  final String id, title, body;
  final IconData icon;
  final List<(String, FutureOr<void> Function())> actions;

  @override
  State<_NoticeCard> createState() => _NoticeCardState();
}

class _NoticeCardState extends State<_NoticeCard> {
  final _first = FocusNode(debugLabel: 'dia-aviso');

  @override
  void dispose() {
    _first.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final m = RensiMetrics.of(context);
    return Padding(
      padding: widget.padding ?? EdgeInsets.symmetric(horizontal: m.marginH),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: RensiRadius.containerAll,
        ),
        child: Padding(
          padding: const EdgeInsets.all(RensiSpace.s4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(widget.icon, size: m.iconSize, color: c.accentText),
                  const SizedBox(width: RensiSpace.s3),
                  Expanded(
                    child: Text(
                      widget.title,
                      style: t.heading.copyWith(color: c.text),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: RensiSpace.s1),
              Text(widget.body, style: t.body.copyWith(color: c.text2)),
              const SizedBox(height: RensiSpace.s3),
              Focus(
                // Se entra por la acción principal, no por «Descartar».
                canRequestFocus: false,
                skipTraversal: true,
                onFocusChange: (f) {
                  if (f) _first.requestFocus();
                },
                child: Wrap(
                  spacing: RensiSpace.s2,
                  runSpacing: RensiSpace.s2,
                  children: [
                    for (final (i, (label, action)) in widget.actions.indexed)
                      RensiButton(
                        key: ValueKey('f:aviso:${widget.id}:$i'),
                        focusNode: i == 0 ? _first : null,
                        label: label,
                        onPressed: () => action(),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
