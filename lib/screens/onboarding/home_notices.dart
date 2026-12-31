import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/diagnostics/diagnostics_boot.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/diagnostics/diagnostics_screen.dart';
import 'package:rensi_iptv/screens/tmdb_onboarding_screen.dart';
import 'package:rensi_iptv/services/tmdb_credentials_service.dart';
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

/// El aviso del Inicio, uno como mucho y por este orden: Rensi se cerró, hay
/// versión nueva, novedades, y «Completa tu configuración». Sin nada que decir
/// no ocupa sitio.
class HomeNotices extends StatefulWidget {
  const HomeNotices({super.key, this.tasks = const [], this.updater});

  /// Lo que añaden otros módulos a «Completa tu configuración». La clave de
  /// TMDb ya viene puesta.
  final List<SetupTask> tasks;
  final UpdateController? updater;

  @override
  State<HomeNotices> createState() => _HomeNoticesState();
}

class _HomeNoticesState extends State<HomeNotices> {
  late final _updater = widget.updater ?? UpdateController.instance;
  List<SetupTask> _pending = const [];
  bool _dismissed = true;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    unawaited(_loadTasks());
  }

  Future<void> _loadTasks() async {
    final all = [
      SetupTask(
        id: 'tmdb',
        icon: RensiIcons.movies,
        title: context.loc.dia_task_tmdb,
        isDone: TmdbCredentialsService.hasStoredCredential,
        open: (context) => TmdbOnboardingScreen(
            onDone: () => Navigator.of(context).pop()),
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

  Future<void> _openTask(SetupTask task) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: task.open));
    if (mounted) await _loadTasks();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([DiagnosticsBoot.crash, _updater]),
        builder: (context, _) {
          final loc = context.loc;
          if (DiagnosticsBoot.crash.value != null) {
            return _NoticeCard(
              id: 'cierre',
              icon: RensiIcons.warning,
              title: loc.dia_crash_title,
              body: loc.dia_crash_body,
              actions: [
                (loc.dia_crash_report, () async {
                  final done = DiagnosticsBoot.dismissCrash;
                  await Navigator.of(context)
                      .push(DiagnosticsScreen.route(initial: 'export'));
                  await done();
                }),
                (loc.dia_dismiss, DiagnosticsBoot.dismissCrash),
              ],
            );
          }
          if (_updater.stage == UpdateStage.available ||
              _updater.stage == UpdateStage.ready) {
            return _NoticeCard(
              id: 'version',
              icon: RensiIcons.refresh,
              title: loc.dia_update_toast('${_updater.release?.version ?? ''}'),
              body: loc.dia_update_card_body,
              actions: [
                (loc.dia_view, () =>
                    Navigator.of(context).push(UpdateScreen.route())),
                (loc.dia_up_skip, _updater.skip),
              ],
            );
          }
          if (_updater.justUpdated) {
            return _NoticeCard(
              id: 'novedades',
              icon: RensiIcons.check,
              title: loc.dia_updated_to('${_updater.installed?.version ?? ''}'),
              body: loc.dia_updated_body,
              actions: [
                (loc.dia_whats_new,
                    () => showWhatsNew(context, updater: _updater)),
                (loc.dia_dismiss, _updater.dismissWhatsNew),
              ],
            );
          }
          if (_dismissed || _pending.isEmpty) return const SizedBox.shrink();
          return _NoticeCard(
            id: 'configurar',
            icon: RensiIcons.settings,
            title: loc.dia_setup_title,
            body: loc.dia_setup_body,
            actions: [
              for (final t in _pending) (t.title, () => _openTask(t)),
              (loc.dia_dismiss, () async {
                await UserPreferences.setSetupCardDismissed(true);
                if (mounted) setState(() => _dismissed = true);
              }),
            ],
          );
        },
      );
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({
    required this.id,
    required this.icon,
    required this.title,
    required this.body,
    required this.actions,
  });

  final String id, title, body;
  final IconData icon;
  final List<(String, FutureOr<void> Function())> actions;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final m = RensiMetrics.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: m.marginH),
      child: DecoratedBox(
        decoration: BoxDecoration(
            color: c.surface, borderRadius: RensiRadius.containerAll),
        child: Padding(
          padding: const EdgeInsets.all(RensiSpace.s4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: m.iconSize, color: c.accentText),
                  const SizedBox(width: RensiSpace.s3),
                  Expanded(
                      child: Text(title,
                          style: t.heading.copyWith(color: c.text))),
                ],
              ),
              const SizedBox(height: RensiSpace.s1),
              Text(body, style: t.body.copyWith(color: c.text2)),
              const SizedBox(height: RensiSpace.s3),
              Wrap(
                spacing: RensiSpace.s2,
                runSpacing: RensiSpace.s2,
                children: [
                  for (final (i, (label, action)) in actions.indexed)
                    RensiButton(
                      key: ValueKey('f:aviso:$id:$i'),
                      label: label,
                      onPressed: () => action(),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
