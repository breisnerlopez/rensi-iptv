import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/guia_icons.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/epg/epg_format.dart';
import 'package:rensi_iptv/screens/epg/epg_text_field.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/services/epg/epg_repository.dart';
import 'package:rensi_iptv/services/epg/epg_settings.dart';
import 'package:rensi_iptv/services/epg_refresh_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';

/// Abre «Fuentes de guía». Sirve igual desde la guía que desde Ajustes.
Future<void> openEpgSources(BuildContext context) =>
    Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => const EpgSourcesScreen()));

/// Fuentes de guía: añadir, activar, corregir la hora, actualizar y limpiar.
class EpgSourcesScreen extends StatefulWidget {
  const EpgSourcesScreen({super.key, this.repository, this.service});
  final EpgRepository? repository;
  final EpgRefreshService? service;

  @override
  State<EpgSourcesScreen> createState() => _EpgSourcesScreenState();
}

class _EpgSourcesScreenState extends State<EpgSourcesScreen> {
  late final EpgRepository _repo = widget.repository ?? EpgRepository.instance;
  late final EpgRefreshService _service =
      widget.service ?? EpgRefreshService.instance;
  final TextEditingController _url = TextEditingController();

  List<EpgSourceConfig>? _sources;
  Map<String, EpgSourceStatus> _status = const {};
  Map<String, Playlist> _playlists = const {};
  bool _mobileData = false;
  int _hours = 12, _retention = 1, _future = 7, _bytes = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _repo.changes.addListener(_load);
    EpgRefreshService.state.addListener(_onState);
    _load();
  }

  @override
  void dispose() {
    _repo.changes.removeListener(_load);
    EpgRefreshService.state.removeListener(_onState);
    _url.dispose();
    super.dispose();
  }

  bool _wasRunning = false;
  void _onState() {
    final running = EpgRefreshService.state.value.running;
    // Al terminar, bien o mal, cambia lo que dice cada fuente.
    if (_wasRunning && !running) _load();
    _wasRunning = running;
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    final playlists = await getIt<AppDatabase>().getAllPlaylists();
    final sources = await _service.sources();
    var status = <String, EpgSourceStatus>{};
    var bytes = 0;
    try {
      status = {for (final s in await _repo.statuses()) s.sourceId: s};
      bytes = await _repo.sizeOnDisk();
    } catch (_) {}
    final hours = await UserPreferences.getEpgAutoRefreshHours();
    final mobileData = await UserPreferences.getEpgMobileData();
    final retention = await UserPreferences.getEpgRetentionDays();
    final future = await UserPreferences.getEpgFutureDays();
    if (!mounted) return;
    setState(() {
      _playlists = {for (final p in playlists) p.id: p};
      _sources = sources;
      _status = status;
      _bytes = bytes;
      _hours = hours;
      _mobileData = mobileData;
      _retention = retention;
      _future = future;
    });
  }

  String _name(EpgSourceConfig s) {
    final loc = context.loc;
    if (s.isPanel) {
      final list = _playlists[s.playlistId]?.name;
      return list == null ? loc.epg_source_panel : '${loc.epg_source_panel} · $list';
    }
    if (s.name.isNotEmpty) return s.name;
    // Solo el servidor: la dirección completa suele llevar la contraseña.
    return Uri.tryParse(s.url)?.host ?? loc.epg_source_xmltv;
  }

  String _describe(EpgSourceConfig s) {
    final loc = context.loc;
    final state = EpgRefreshService.state.value;
    if (state.sourceId == s.id) {
      final f = state.progress?.fraction;
      return '${loc.epg_updating}${f == null ? '' : ' ${(f * 100).round()} %'}';
    }
    if (!s.enabled) return loc.epg_source_off;
    final st = _status[s.id];
    final parts = <String>[];
    final ok = st?.lastSuccess;
    if (st?.error != null) parts.add(_problem(st!.error!));
    if (ok != null) {
      final when = DateFormat('d MMM HH:mm',
              Localizations.localeOf(context).toString())
          .format(ok);
      parts.add(loc.epg_source_status(st!.matched, when));
    }
    if (parts.isEmpty) parts.add(loc.epg_source_never);
    if (s.shiftMinutes != 0) parts.add(_shift(s.shiftMinutes));
    return parts.join(' · ');
  }

  String _problem(String code) => epgProblem(context.loc, code);

  static String _shift(int minutes) {
    final a = minutes.abs();
    return '${minutes < 0 ? '−' : '+'}${a ~/ 60}:${'${a % 60}'.padLeft(2, '0')} h';
  }

  Future<void> _refresh(Future<Object?> Function() run) async {
    try {
      await run();
      if (mounted) RensiToast.show(context, context.loc.epg_updated);
    } on EpgRefreshException catch (e) {
      if (mounted && e.code != 'cancelled') {
        RensiToast.show(context, _problem(e.code), isError: true);
      }
    }
  }

  Future<void> _refreshAll() async {
    final p = AppState.currentPlaylist;
    if (p != null) await _refresh(() => _service.refreshAll(p));
  }

  Future<void> _add() async {
    final url = _url.text;
    if (!EpgSettings.isValidUrl(url)) {
      setState(() => _error = context.loc.epg_error_url);
      return;
    }
    final source = await _service.addSource(url);
    if (!mounted) return;
    if (source == null) {
      setState(() => _error = context.loc.epg_source_exists);
      return;
    }
    _url.clear();
    setState(() => _error = null);
    await _load();
    await _refresh(() => _service.refreshSource(source));
  }

  Future<void> _open(EpgSourceConfig source) async {
    final action = await showRensiPanel<String>(
      context,
      title: _name(source),
      builder: (context) => _SourcePanel(
        source: source,
        onChanged: (s) => unawaited(_service.updateSource(s).then((_) => _load())),
      ),
    );
    if (!mounted) return;
    if (action == 'refresh') {
      final now = (await _service.sources())
          .where((s) => s.id == source.id)
          .firstOrNull;
      if (now != null) await _refresh(() => _service.refreshSource(now));
    } else if (action == 'remove') {
      await _service.removeSource(source.id);
      await _load();
    }
  }

  Future<void> _clear() async {
    final loc = context.loc;
    final yes = await showRensiDialog<bool>(
      context,
      title: loc.epg_clear,
      message: loc.epg_clear_hint,
      actions: [
        RensiDialogAction(label: loc.dis_cancel, value: false),
        RensiDialogAction(
            label: loc.epg_clear_confirm,
            value: true,
            style: RensiButtonStyle.destructive),
      ],
    );
    if (yes != true) return;
    await _service.clear();
    if (mounted) RensiToast.show(context, loc.epg_cleared);
  }

  Future<void> _pickHours() async {
    final loc = context.loc;
    final v = await showRensiChoice<int>(
      context,
      title: loc.epg_auto_refresh,
      options: [
        (0, loc.epg_auto_refresh_off),
        for (final h in const [6, 12, 24, 48]) (h, loc.epg_every_hours(h)),
      ],
      current: _hours,
    );
    if (v == null) return;
    await UserPreferences.setEpgAutoRefreshHours(v);
    await _load();
  }

  @override
  Widget build(BuildContext context) => RensiScreen(
        child: Builder(builder: (context) {
          final loc = context.loc;
          final m = RensiMetrics.of(context);
          final c = RensiColors.of(context);
          final t = RensiType.of(context);
          final sources = _sources;
          if (sources == null) return const Center(child: RensiLoadingDots());
          final running = EpgRefreshService.state.value.running;
          Widget gap(String text) => Padding(
                padding: EdgeInsets.fromLTRB(
                    m.rowPadding, m.sectionGap, m.rowPadding, RensiSpace.s2),
                child: Text(text,
                    style: t.heading.copyWith(color: c.text2)),
              );
          return SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: ListView(
                  padding: m.screenPadding,
                  children: [
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: m.rowPadding),
                      child: Text(loc.epg_sources,
                          style: t.title.copyWith(color: c.text)),
                    ),
                    const SizedBox(height: RensiSpace.s2),
                    RensiListRow(
                      key: const ValueKey('f:fuentes:actualizar'),
                      title: running ? loc.epg_stop_update : loc.epg_update_now,
                      subtitle: loc.epg_storage(
                          (_bytes / (1024 * 1024)).toStringAsFixed(1)),
                      icon: running ? RensiIcons.close : RensiIcons.refresh,
                      autofocus: true,
                      onPressed: running ? _service.cancel : _refreshAll,
                    ),
                    for (final (i, s) in sources.indexed)
                      RensiListRow(
                        key: ValueKey('f:fuentes:$i'),
                        title: _name(s),
                        subtitle: _describe(s),
                        icon: s.isPanel ? RensiIcons.live : GuiaIcons.link,
                        chevron: true,
                        onPressed: () => _open(s),
                      ),
                    gap(loc.epg_add_source),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          vertical: RensiSpace.s1),
                      child: EpgTextField(
                        controller: _url,
                        label: loc.epg_xmltv_url,
                        hint: 'https://…',
                        icon: GuiaIcons.link,
                        error: _error,
                        keyboardType: TextInputType.url,
                      ),
                    ),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: RensiButton(
                        key: const ValueKey('f:fuentes:anadir'),
                        label: loc.epg_add,
                        icon: RensiIcons.add,
                        onPressed: _add,
                      ),
                    ),
                    gap(loc.epg_options),
                    RensiListRow(
                      key: const ValueKey('f:fuentes:horas'),
                      title: loc.epg_auto_refresh,
                      value: _hours == 0
                          ? loc.epg_auto_refresh_off
                          : loc.epg_every_hours(_hours),
                      icon: GuiaIcons.now,
                      onPressed: _pickHours,
                    ),
                    if (!m.isTv)
                      RensiListRow.toggle(
                        key: const ValueKey('f:fuentes:datos'),
                        title: loc.epg_mobile_data,
                        subtitle: loc.epg_mobile_data_hint,
                        on: _mobileData,
                        onChanged: (on) async {
                          await UserPreferences.setEpgMobileData(on);
                          await _load();
                        },
                      ),
                    RensiListRow.stepper(
                      key: const ValueKey('f:fuentes:futuro'),
                      title: loc.epg_future_days,
                      value: '$_future',
                      icon: GuiaIcons.day,
                      onStep: (d) async {
                        await UserPreferences.setEpgFutureDays(_future + d);
                        await _load();
                      },
                    ),
                    RensiListRow.stepper(
                      key: const ValueKey('f:fuentes:pasado'),
                      title: loc.epg_retention_days,
                      value: '$_retention',
                      icon: RensiIcons.history,
                      onStep: (d) async {
                        await UserPreferences.setEpgRetentionDays(
                            _retention + d);
                        await _load();
                      },
                    ),
                    RensiListRow(
                      key: const ValueKey('f:fuentes:limpiar'),
                      title: loc.epg_clear,
                      icon: RensiIcons.delete,
                      destructive: true,
                      onPressed: _clear,
                    ),
                  ],
                ),
              ),
            ),
          );
        }),
      );
}

class _SourcePanel extends StatefulWidget {
  const _SourcePanel({required this.source, required this.onChanged});
  final EpgSourceConfig source;
  final ValueChanged<EpgSourceConfig> onChanged;

  @override
  State<_SourcePanel> createState() => _SourcePanelState();
}

class _SourcePanelState extends State<_SourcePanel> {
  late EpgSourceConfig _s = widget.source;

  void _set(EpgSourceConfig s) {
    setState(() => _s = s);
    widget.onChanged(s);
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return ListView(shrinkWrap: true, padding: EdgeInsets.zero, children: [
      RensiListRow(
        key: const ValueKey('f:fuente:actualizar'),
        title: loc.epg_update_now,
        icon: RensiIcons.refresh,
        autofocus: true,
        onPressed: () => Navigator.of(context).pop('refresh'),
      ),
      RensiListRow.toggle(
        key: const ValueKey('f:fuente:activa'),
        title: loc.epg_source_use,
        on: _s.enabled,
        onChanged: (on) => _set(_s.copyWith(enabled: on)),
      ),
      RensiListRow.stepper(
        key: const ValueKey('f:fuente:desfase'),
        title: loc.epg_shift,
        value: _SourcesFormat.shift(_s.shiftMinutes),
        onStep: (d) => _set(_s.copyWith(
            shiftMinutes: (_s.shiftMinutes + d * 30).clamp(-720, 720))),
      ),
      if (!_s.isPanel)
        RensiListRow(
          key: const ValueKey('f:fuente:quitar'),
          title: loc.epg_source_remove,
          icon: RensiIcons.delete,
          destructive: true,
          onPressed: () => Navigator.of(context).pop('remove'),
        ),
    ]);
  }
}

abstract final class _SourcesFormat {
  static String shift(int minutes) =>
      minutes == 0 ? '0:00' : _EpgSourcesScreenState._shift(minutes);
}
