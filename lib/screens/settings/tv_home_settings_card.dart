import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/redesign/rensi_settings.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/tv_home_service.dart';
import 'package:rensi_iptv/widgets/section_title_widget.dart';

/// Settings → "Pantalla de inicio de Google TV": which rows Rensi publishes on
/// the TV home screen and whether unfinished titles feed "Seguir viendo".
///
/// Renders nothing on devices without a TV home screen (phones, old TVs), so
/// the host can include it unconditionally. Each switch saves and republishes
/// at once; the subtitle shows what the launcher actually holds afterwards.
///
/// What the switches mean depends on the home app ([TvHomeLauncher]):
///
///  - Google TV shows a single row per app: the switches choose what goes in
///    it, what was left unfinished first (its own "Seguir viendo" did not show it
///    where it was tried, with the app installed by hand), and nothing is said about visibility, which it does not
///    report;
///  - the Android TV launcher shows a row per switch, but only the first one on
///    its own: turning another on asks the user through a system dialog, and a
///    row still not shown says so and offers to ask again;
///  - any other home app: a row per switch, without claiming it is shown unless
///    the home app says so.
class TvHomeSettingsCard extends StatefulWidget {
  const TvHomeSettingsCard({super.key});

  @override
  State<TvHomeSettingsCard> createState() => _TvHomeSettingsCardState();
}

class _TvHomeSettingsCardState extends State<TvHomeSettingsCard> {
  bool _supported = false;
  bool _movies = true, _series = true, _live = true, _watchNext = true;
  Map<String, int> _published = const {};
  int _resumeCards = 0;
  Map<String, bool> _visible = const {};
  TvHomeLauncher _launcher = TvHomeLauncher.other;

  /// Whether anything on this TV answers the "add this row?" request.
  bool _canRequest = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final supported = await TvHomeService.instance.isSupported();
    if (!supported) return;
    final movies = await UserPreferences.getTvHomePublishMovies();
    final series = await UserPreferences.getTvHomePublishSeries();
    final live = await UserPreferences.getTvHomePublishLive();
    final watchNext = await UserPreferences.getTvHomeWatchNext();
    final status = await TvHomeService.instance.status();
    if (!mounted) return;
    setState(() {
      _supported = true;
      _movies = movies;
      _series = series;
      _live = live;
      _watchNext = watchNext;
      _applyStatus(status);
    });
  }

  void _applyStatus(Map<String, dynamic> status) {
    final channels = (status['channels'] as Map?) ?? const {};
    final browsable = (status['browsable'] as Map?) ?? const {};
    _launcher = TvHomeLauncher.fromPackage(status['launcher'] as String?);
    _canRequest = status['requestHandler'] != null;
    if (_launcher.singleRow) {
      // Rows that no longer stand on their own: count each type in the one row.
      final cards = ((status['cards'] as Map?)?[TvHomeRow.combinedKey] as Map?);
      _published = {
        for (final row in TvHomeRow.values)
          row.key: (cards?[row.cardType] as num?)?.toInt() ?? 0,
      };
      _resumeCards =
          (cards?[TvHomePayloads.resumeIdPrefix] as num?)?.toInt() ?? 0;
    } else {
      _published = {
        for (final e in channels.entries) '${e.key}': (e.value as num).toInt(),
      };
    }
    _visible = {for (final e in browsable.entries) '${e.key}': e.value == true};
  }

  Future<void> _refreshStatus() async {
    final status = await TvHomeService.instance.status();
    if (mounted) setState(() => _applyStatus(status));
  }

  /// Published but not shown by the TV. Only the Android TV launcher can be
  /// believed when it says so.
  bool _isHidden(TvHomeRow row) =>
      _launcher == TvHomeLauncher.androidTv &&
      (_published[row.key] ?? 0) > 0 &&
      _visible[row.key] == false;

  /// [row] is set for the three row switches; turning one on is the user
  /// action the system requires before it offers to add the row.
  Future<void> _set(
    Future<void> Function(bool) save,
    bool value,
    void Function() apply, {
    TvHomeRow? row,
  }) async {
    // Row titles follow the app language (read before the first await).
    final loc = context.loc;
    setState(apply);
    await save(value);
    TvHomeService.instance.rowTitle = (row) => switch (row) {
          TvHomeRow.movies => loc.tv_home_row_movies,
          TvHomeRow.series => loc.tv_home_row_series,
          TvHomeRow.live => loc.tv_home_row_live,
        };
    await TvHomeService.instance.sync();
    await _refreshStatus();
    if (value && row != null && mounted && _canRequest && _isHidden(row)) {
      await _show(row);
    }
  }

  Future<void> _show(TvHomeRow row) async {
    await TvHomeService.instance.requestRowVisible(row);
    await _refreshStatus();
  }

  String _state(TvHomeRow row) {
    final n = _published[row.key] ?? 0;
    final loc = context.loc;
    if (n <= 0) return loc.tv_home_not_published;
    if (_launcher.singleRow) return loc.tv_home_in_row(n);
    if (_isHidden(row)) return loc.tv_home_published_hidden(n);
    return _visible[row.key] == true
        ? loc.tv_home_published(n)
        : loc.tv_home_sent_unknown(n);
  }

  Future<void> _showDiagnostics() async {
    final report = await TvHomeService.instance.diagnostics();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => _DiagnosticsDialog(report: report),
    );
  }

  List<Widget> _row({
    required TvHomeRow row,
    required String id,
    required IconData icon,
    required String title,
    required bool value,
    required Future<void> Function(bool) save,
    required void Function(bool) apply,
  }) =>
      [
        const Divider(height: 1),
        SwitchListTile(
          key: ValueKey('tvHome$id'),
          secondary: Icon(icon),
          title: Text(title),
          subtitle: Text(_state(row)),
          value: value,
          onChanged: (v) => _set(save, v, () => apply(v), row: row),
        ),
        if (value && _canRequest && _isHidden(row))
          ListTile(
            key: ValueKey('tvHomeShow$id'),
            leading: const Icon(Icons.add_to_home_screen),
            title: Text(context.loc.tv_home_add_row),
            subtitle: Text(context.loc.tv_home_add_row_subtitle),
            onTap: () => _show(row),
          ),
      ];

  @override
  Widget build(BuildContext context) {
    if (!_supported) return const SizedBox.shrink();
    final loc = context.loc;
    final single = _launcher.singleRow;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitleWidget(title: loc.tv_home_section),
        RensiSettingsCard(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.tv),
                title: Text(
                  single
                      ? loc.gtv_single_row_subtitle
                      : loc.tv_home_section_subtitle,
                ),
              ),
              ..._row(
                row: TvHomeRow.movies,
                id: 'Movies',
                icon: Icons.movie_outlined,
                title: single ? loc.tv_home_include_movies : loc.tv_home_movies,
                value: _movies,
                save: UserPreferences.setTvHomePublishMovies,
                apply: (v) => _movies = v,
              ),
              ..._row(
                row: TvHomeRow.series,
                id: 'Series',
                icon: Icons.video_library_outlined,
                title: single ? loc.tv_home_include_series : loc.tv_home_series,
                value: _series,
                save: UserPreferences.setTvHomePublishSeries,
                apply: (v) => _series = v,
              ),
              ..._row(
                row: TvHomeRow.live,
                id: 'Live',
                icon: Icons.live_tv_outlined,
                title: single ? loc.tv_home_include_live : loc.tv_home_live,
                value: _live,
                save: UserPreferences.setTvHomePublishLive,
                apply: (v) => _live = v,
              ),
              const Divider(height: 1),
              SwitchListTile(
                key: const ValueKey('tvHomeWatchNext'),
                secondary: const Icon(Icons.history),
                title: Text(
                  single ? loc.gtv_resume_in_row : loc.tv_home_watch_next,
                ),
                subtitle: Text(
                  single
                      ? loc.gtv_resume_in_row_subtitle(_resumeCards)
                      : loc.tv_home_watch_next_subtitle,
                ),
                value: _watchNext,
                onChanged: (v) => _set(
                  UserPreferences.setTvHomeWatchNext,
                  v,
                  () => _watchNext = v,
                ),
              ),
              const Divider(height: 1),
              // In plain sight rather than behind a long press, which a remote
              // control can't do on a list tile.
              ListTile(
                key: const ValueKey('tvHomeDiagnostics'),
                leading: const Icon(Icons.troubleshoot),
                title: Text(loc.tv_home_diagnostics),
                subtitle: Text(loc.tv_home_diagnostics_subtitle),
                onTap: _showDiagnostics,
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
      ],
    );
  }
}

/// The report of [TvHomeService.diagnostics]. Every section takes the focus, so
/// that the remote can scroll through them; the button copies all of it.
class _DiagnosticsDialog extends StatelessWidget {
  const _DiagnosticsDialog({required this.report});

  final Map<String, Object?> report;

  static final _json = JsonEncoder.withIndent('  ', (value) => '$value');

  Future<void> _copy(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final done = context.loc.copied_to_clipboard;
    await Clipboard.setData(ClipboardData(text: _json.convert(report)));
    messenger?.showSnackBar(SnackBar(content: Text(done)));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(context.loc.tv_home_diagnostics),
        content: SizedBox(
          width: 720,
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final e in report.entries)
                // A list is split up: a section taller than the screen could
                // not be read to the end with a remote.
                if (e.value case final List<Object?> items)
                  for (final (i, item) in items.indexed)
                    _section(context, '${e.key} ${i + 1}', item)
                else
                  _section(context, e.key, e.value),
            ],
          ),
        ),
        actions: [
          TextButton(
            key: const ValueKey('tvHomeDiagnosticsCopy'),
            onPressed: () => _copy(context),
            child: Text(MaterialLocalizations.of(context).copyButtonLabel),
          ),
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(),
            child: Text(context.loc.close),
          ),
        ],
      );

  Widget _section(BuildContext context, String name, Object? value) => ListTile(
        dense: true,
        title: Text(name),
        subtitle: Text(
          _json.convert(value),
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
        ),
        onTap: () => _copy(context),
      );
}
