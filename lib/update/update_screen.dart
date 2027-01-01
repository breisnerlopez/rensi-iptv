import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/diagnostico_sections.dart';
import 'package:rensi_iptv/diagnostics/storage_report.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/update/release_feed.dart';
import 'package:rensi_iptv/update/update_controller.dart';
import 'package:rensi_iptv/update/update_texts.dart';

/// Ajustes → Actualizaciones: estado, novedades, descarga e instalación.
class UpdateScreen extends StatefulWidget {
  const UpdateScreen({super.key, this.controller, this.tag});

  final UpdateController? controller;

  /// Versión concreta que ofrecer (`rensi://update?tag=…`).
  final String? tag;

  static Route<void> route({String? tag}) =>
      MaterialPageRoute<void>(builder: (_) => UpdateScreen(tag: tag));

  @override
  State<UpdateScreen> createState() => _UpdateScreenState();
}

class _UpdateScreenState extends State<UpdateScreen> {
  late final UpdateController _updater =
      widget.controller ?? UpdateController.instance;
  // El botón principal cambia de texto y de función según el estado, pero es
  // siempre el mismo nodo: el mando no pierde el foco a mitad de una descarga.
  final _main = FocusNode(debugLabel: 'dia-update-main');
  // También aquí: en modo seguro nadie más escucha la vuelta a la app tras dar
  // el permiso de instalar.
  late final _lifecycle = AppLifecycleListener(onResume: _updater.onResumed);
  String _every = 'daily', _channel = 'stable';

  @override
  void initState() {
    super.initState();
    _lifecycle;
    unawaited(_load());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final tag = widget.tag;
      if (tag != null) {
        unawaited(_updater.offer(tag));
      } else if (_updater.stage == UpdateStage.idle ||
          _updater.stage == UpdateStage.upToDate ||
          _updater.stage == UpdateStage.failed) {
        unawaited(_updater.check());
      }
    });
  }

  Future<void> _load() async {
    final every = await UserPreferences.getUpdateCheck();
    final app = await _updater.loadInstalled();
    final channel = await UserPreferences.getUpdateChannel(
      isQa: app?.isQa ?? false,
    );
    if (mounted) {
      setState(() {
        _every = every;
        _channel = channel;
      });
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _main.dispose();
    super.dispose();
  }

  Future<void> _chooseEvery() async {
    final loc = context.loc;
    final v = await showRensiChoice<String>(
      context,
      title: loc.dia_up_every,
      options: [
        ('daily', loc.dia_up_daily),
        ('weekly', loc.dia_up_weekly),
        ('never', loc.dia_up_never),
      ],
      current: _every,
    );
    if (v == null) return;
    await UserPreferences.setUpdateCheck(v);
    if (mounted) setState(() => _every = v);
  }

  Future<void> _toggleBeta(bool on) async {
    final value = on ? 'beta' : 'stable';
    setState(() => _channel = value);
    await UserPreferences.setUpdateChannel(
      value,
      isQa: _updater.installed?.isQa ?? false,
    );
    await _updater.check();
  }

  Future<void> _permission() async {
    if (!await _updater.openPermission() && mounted) {
      RensiToast.show(
        context,
        context.loc.dia_up_no_permission_screen,
        isError: true,
      );
    }
  }

  (String, IconData, VoidCallback) _action() {
    final loc = context.loc;
    return switch (_updater.stage) {
      UpdateStage.available => (
        loc.dia_up_download,
        RensiIcons.download,
        _updater.download,
      ),
      UpdateStage.downloading => (
        loc.dis_cancel,
        RensiIcons.close,
        _updater.cancelDownload,
      ),
      UpdateStage.ready => (
        loc.dia_up_install,
        RensiIcons.downloadDone,
        _updater.install,
      ),
      UpdateStage.needsPermission => (
        loc.dia_up_allow,
        RensiIcons.unlock,
        _permission,
      ),
      UpdateStage.failed => (loc.dis_retry, RensiIcons.refresh, _updater.retry),
      _ => (loc.dia_up_check, RensiIcons.refresh, _updater.check),
    };
  }

  String _status() {
    final loc = context.loc;
    final r = _updater.release;
    final decimal = NumberFormat.decimalPattern(
      loc.localeName,
    ).symbols.DECIMAL_SEP;
    String size(int n) => formatBytes(n, decimal: decimal);
    return switch (_updater.stage) {
      UpdateStage.idle || UpdateStage.checking => loc.dia_up_checking,
      UpdateStage.upToDate => loc.dia_up_to_date,
      UpdateStage.available => loc.dia_up_available(
        '${r?.version ?? ''}',
        size(_updater.asset?.size ?? 0),
      ),
      UpdateStage.downloading => loc.dia_up_downloading(
        size(_updater.received),
        size(_updater.total),
      ),
      UpdateStage.verifying => loc.dia_up_verifying,
      UpdateStage.ready => loc.dia_up_ready('${r?.version ?? ''}'),
      UpdateStage.needsPermission => loc.dia_up_permission,
      UpdateStage.installing => loc.dia_up_installing,
      UpdateStage.failed => updateProblemText(
        loc,
        _updater.problem ?? UpdateProblem.server,
      ),
    };
  }

  // Actúa sin preguntar (botones directos): solo con el mando de la TV.
  @override
  Widget build(BuildContext context) => TvOnlyScreen(
      reason: 'actualizacion', child: Builder(builder: _screen));

  Widget _screen(BuildContext context) {
    final m = RensiMetrics.of(context);
    return RensiScreen(
      appBar: m.isTv ? null : AppBar(title: Text(context.loc.dia_update_title)),
      child: SafeArea(
        child: ListenableBuilder(
          listenable: _updater,
          builder: (context, _) => SingleChildScrollView(
            padding: m.screenPadding,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: _body(context, m),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context, RensiMetrics m) {
    final loc = context.loc;
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final stage = _updater.stage;
    final failed = stage == UpdateStage.failed;
    final (label, icon, action) = _action();
    // Mientras trabaja sin que se pueda parar, el botón sigue ahí (con puntos)
    // para no soltar el foco.
    final waiting = switch (stage) {
      UpdateStage.checking ||
      UpdateStage.verifying ||
      UpdateStage.installing => true,
      _ => false,
    };
    final offering = switch (stage) {
      UpdateStage.available ||
      UpdateStage.downloading ||
      UpdateStage.verifying ||
      UpdateStage.ready ||
      UpdateStage.needsPermission ||
      UpdateStage.installing => true,
      _ => false,
    };
    final app = _updater.installed;
    final notes = plainReleaseNotes(_updater.release?.notes ?? '');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (m.isTv) ...[
          Text(loc.dia_update_title, style: t.title),
          const SizedBox(height: RensiSpace.s1),
        ],
        if (app != null)
          Text(
            loc.dia_up_installed('${app.version}', '${app.build}'),
            style: t.label.copyWith(color: c.text2),
          ),
        const SizedBox(height: RensiSpace.s4),
        Semantics(
          liveRegion: true,
          child: Text(
            _status(),
            style: t.bodyLarge.copyWith(color: failed ? c.errorText : c.text),
          ),
        ),
        if (failed && _updater.problemDetail != null)
          Text(
            _updater.problemDetail!,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: t.caption.copyWith(color: c.text2),
          ),
        if (stage == UpdateStage.downloading ||
            stage == UpdateStage.verifying) ...[
          const SizedBox(height: RensiSpace.s3),
          RensiProgressBar(
            value: stage == UpdateStage.verifying ? null : _updater.progress,
            height: 6,
          ),
        ],
        const SizedBox(height: RensiSpace.s4),
        Wrap(
          spacing: RensiSpace.s2,
          runSpacing: RensiSpace.s2,
          children: [
            RensiButton.primary(
              key: const ValueKey('f:actualizar:principal'),
              label: label,
              icon: icon,
              loading: waiting,
              autofocus: true,
              focusNode: _main,
              onPressed: waiting ? () {} : action,
            ),
            if (stage == UpdateStage.available || stage == UpdateStage.ready)
              RensiButton(
                key: const ValueKey('f:actualizar:omitir'),
                label: loc.dia_up_skip,
                onPressed: () {
                  _main.requestFocus();
                  unawaited(_updater.skip());
                },
              ),
          ],
        ),
        if (failed &&
            _needsAdb(_updater.problem) &&
            _updater.release != null) ...[
          const SizedBox(height: RensiSpace.s4),
          RensiReadable(
            loc.dia_up_adb_body(_adbCommand(_updater.asset)),
            heading: loc.dia_up_adb,
          ),
        ],
        if (offering && notes.isNotEmpty) ...[
          const SizedBox(height: RensiSpace.s4),
          Text(loc.dia_whats_new, style: t.heading),
          for (final paragraph in notes.split('\n\n')) RensiReadable(paragraph),
        ],
        const SizedBox(height: RensiSpace.s5),
        RensiRowGroup(
          children: [
            RensiListRow(
              key: const ValueKey('f:actualizar:cada'),
              title: loc.dia_up_every,
              subtitle: loc.dia_up_every_help,
              value: switch (_every) {
                'weekly' => loc.dia_up_weekly,
                'never' => loc.dia_up_never,
                _ => loc.dia_up_daily,
              },
              onPressed: _chooseEvery,
            ),
            RensiListRow.toggle(
              key: const ValueKey('f:actualizar:beta'),
              title: loc.dia_up_beta,
              subtitle: loc.dia_up_beta_help,
              on: _channel == 'beta',
              onChanged: _updater.busy ? (_) {} : _toggleBeta,
            ),
          ],
        ),
      ],
    );
  }

  static bool _needsAdb(UpdateProblem? p) =>
      p == UpdateProblem.rejected || p == UpdateProblem.noInstaller;

  static String _adbCommand(ReleaseAsset? asset) =>
      'adb install -r ${asset?.name ?? 'rensi-iptv.apk'}';
}

/// «Novedades» de la versión recién instalada.
Future<void> showWhatsNew(
  BuildContext context, {
  UpdateController? updater,
}) async {
  final u = updater ?? UpdateController.instance;
  final notes = await u.installedNotes();
  u.dismissWhatsNew();
  if (!context.mounted) return;
  final loc = context.loc;
  final text = plainReleaseNotes(notes?.notes ?? '');
  await showRensiDialog<void>(
    context,
    title: loc.dia_updated_to('${u.installed?.version ?? ''}'),
    message: text.isEmpty ? loc.dia_whats_new_none : text,
    actions: [RensiDialogAction(label: loc.dis_close, value: null)],
  );
}
